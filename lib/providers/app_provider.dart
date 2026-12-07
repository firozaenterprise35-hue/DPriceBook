import 'package:flutter/foundation.dart';
import '../models/app_notification.dart';
import '../models/audit_log.dart';
import '../models/backup_log.dart';
import '../models/supabase_check_result.dart';
import '../models/offer.dart';
import '../models/order.dart';
import '../models/payment.dart';
import '../models/price_history.dart';
import '../models/price_model.dart';
import '../models/profile.dart';
import '../models/retailer.dart';
import '../models/scheduled_price.dart';
import '../models/stock_item.dart';
import '../services/audit_service.dart';
import '../services/auth_service.dart';
import '../services/auto_backup_service.dart';
import '../services/dues_service.dart';
import '../services/local_cache_service.dart';
import '../services/notification_service.dart';
import '../services/offer_service.dart';
import '../services/order_service.dart';
import '../services/price_service.dart';
import '../services/stock_service.dart';
import '../services/supabase_check_service.dart';
import '../services/supabase_service.dart';

/// Single app state (provider). All screens read from here.
class AppProvider extends ChangeNotifier {
  final AuthService _auth = AuthService();
  final PriceService _prices = PriceService();
  final LocalCacheService _cache = LocalCacheService();
  final NotificationService _notifications = NotificationService();
  final AutoBackupService _autoBackup = AutoBackupService();
  final OfferService _offers = OfferService();
  final AuditService _audit = AuditService();
  // Phase 3: stock, orders, dues.
  final StockService _stock = StockService();
  final OrderService _orders = OrderService();
  final DuesService _dues = DuesService();

  Profile? profile;
  List<PriceModel> models = [];
  bool isLoading = false;
  bool isOffline = false;
  String? error;
  String searchQuery = '';
  String brandFilter = 'সব';
  String statusFilter = 'সব';

  // Effective Date
  List<ScheduledPrice> scheduledPending = [];
  int dueTodayCount = 0;
  int dueNext7DaysCount = 0;

  // Notifications
  List<AppNotification> notifications = [];
  int get unreadCount => notifications.where((n) => !n.isRead).length;

  // Supabase সংযোগ অবস্থা (Settings → Supabase সংযোগ + ড্যাশবোর্ড)।
  SupabaseCheckResult? lastConnectionCheck;
  String connectionSource = 'জানা নেই';

  // Auto backup
  String autoBackupFrequency = 'weekly';
  DateTime? lastAutoBackup;
  DateTime? get nextAutoBackupDue =>
      _autoBackup.nextDue(lastAutoBackup, autoBackupFrequency);
  List<BackupLog> backupLogs = [];

  // Phase 2: active offers (valid today) + audit logs.
  List<Offer> activeOffers = [];
  List<AuditLog> auditLogs = [];

  // Phase 3: stock, orders, retailers, dues.
  // Stock is staff-only (RLS blocks retailers, so the fetch throws
  // for a retailer login and the list simply stays empty).
  List<StockItem> stockItems = [];
  StockSummary stockSummary = const StockSummary();
  List<Retailer> retailers = [];
  List<ShopOrder> orders = [];
  List<RetailerDue> dues = [];
  double totalOutstanding = 0;

  /// Due of the signed-in retailer (retailer role only).
  RetailerDue? get myDue {
    if (role != UserRole.retailer) return null;
    final mine = retailers.where((r) => r.userId == profile?.id).toList();
    if (mine.isEmpty) return null;
    final found = dues.where((d) => d.retailerId == mine.first.id).toList();
    return found.isEmpty ? null : found.first;
  }

  /// Best active offer for [model] today, or null.
  Offer? offerFor(PriceModel model) =>
      _offers.activeOfferFor(model, activeOffers);

  /// RP after the best active offer (same as RP when no offer).
  double effectiveRp(PriceModel model) =>
      _offers.effectiveRp(model, activeOffers);

  // Guards: due-price + auto-backup checks run at most once per 30 min
  // per refresh cycle, so refresh() can never loop on itself.
  DateTime? _lastDueCheck;
  bool _checkingDue = false;

  UserRole get role => profile?.role ?? UserRole.retailer;
  bool get canSeeDp => role.canSeeDp;
  bool get canEdit => role.canEdit;

  List<PriceModel> get visibleModels {
    var list = models.where((m) => !m.isDeleted).toList();
    if (brandFilter != 'সব') list = list.where((m) => m.brand == brandFilter).toList();
    if (statusFilter != 'সব') {
      list = list.where((m) => m.status == statusFilter).toList();
    }
    if (searchQuery.trim().isNotEmpty) {
      final q = searchQuery.trim().toLowerCase();
      list = list
          .where((m) =>
              m.model.toLowerCase().contains(q) ||
              m.brand.toLowerCase().contains(q) ||
              m.variant.toLowerCase().contains(q))
          .toList();
    }
    return list;
  }

  List<PriceModel> get trashModels => models.where((m) => m.isDeleted).toList();

  double get averageMargin {
    if (models.isEmpty) return 0;
    final withDp = models.where((m) => m.dp > 0).toList();
    if (withDp.isEmpty) return 0;
    return withDp.map((m) => m.retailerMarginPercent).reduce((a, b) => a + b) /
        withDp.length;
  }

  Map<String, double> get brandAverageMargin {
    final map = <String, List<double>>{};
    for (final m in models) {
      if (m.dp <= 0) continue;
      map.putIfAbsent(m.brand, () => []).add(m.retailerMarginPercent);
    }
    return map.map((k, v) => MapEntry(k, v.reduce((a, b) => a + b) / v.length));
  }

  List<PriceModel> get topProfitModels {
    final list = List<PriceModel>.from(models.where((m) => !m.isDeleted));
    list.sort((a, b) => b.retailerProfit.compareTo(a.retailerProfit));
    return list.take(5).toList();
  }

  Future<void> loadProfile() async {
    profile = await _auth.fetchProfile();
    notifyListeners();
    // লগইনের পর সংযোগ অবস্থা যাচাই (best-effort, লগইন আটকায় না)।
    refreshConnectionStatus();
  }

  /// চালু সংযোগ আবার পরীক্ষা করে অবস্থা সংরক্ষণ করুন।
  /// Settings আর ড্যাশবোর্ড এখান থেকে অবস্থা দেখে।
  Future<void> refreshConnectionStatus() async {
    try {
      final url = SupabaseService.activeUrl;
      final key = SupabaseService.activeKey;
      if (!SupabaseService.isInitialized || url == null || key == null) {
        connectionSource = 'সংযোগ নেই';
        lastConnectionCheck = null;
        notifyListeners();
        return;
      }
      connectionSource = SupabaseService.activeSource;
      lastConnectionCheck = await SupabaseCheckService().testConnection(
        url: url,
        key: key,
        authedClient: SupabaseService.client,
        role: role,
        sourceLabel: SupabaseService.activeSource,
      );
    } catch (_) {
      // সংযোগ যাচাই কখনো অ্যাপ আটকায় না।
    }
    notifyListeners();
  }

  /// Settings কার্ডে পরীক্ষা শেষে ফলাফল এখানে রাখা হয়।
  void setConnectionCheck(SupabaseCheckResult result, String source) {
    lastConnectionCheck = result;
    connectionSource = source;
    notifyListeners();
  }

  Future<void> refresh() async {
    isLoading = true;
    error = null;
    notifyListeners();
    try {
      final fresh = await _prices.fetchModels(role: role);
      models = fresh;
      isOffline = false;
      await _cache.saveModels(fresh.where((m) => !m.isDeleted).toList());
      await loadOffers();
      // Phase 3 lists: best-effort, never break the price list.
      await refreshStock();
      await refreshRetailers();
      await refreshOrders();
      await refreshDues();
    } catch (e) {
      isOffline = true;
      error = 'অনলাইন ডেটা পাওয়া যায়নি — অফলাইন ক্যাশ দেখানো হচ্ছে';
      models = await _cache.loadCachedModels();
    } finally {
      isLoading = false;
      notifyListeners();
    }
    // After the list is fresh: apply due scheduled prices, refresh
    // scheduled counts + notifications, and run auto backup if due.
    await runDueChecks();
  }

  /// App start + dashboard refresh hook: due scheduled prices,
  /// scheduled counts, notifications, auto backup (guarded, 30 min).
  Future<void> runDueChecks({bool force = false}) async {
    if (_checkingDue) return;
    final now = DateTime.now();
    if (!force &&
        _lastDueCheck != null &&
        now.difference(_lastDueCheck!).inMinutes < 30) {
      return;
    }
    _checkingDue = true;
    _lastDueCheck = now;
    try {
      if (canEdit) {
        final applied =
            await _prices.applyDueScheduled(byName: profile?.name ?? '');
        if (applied > 0) {
          // Prices changed — reload the list once.
          final fresh = await _prices.fetchModels(role: role);
          models = fresh;
          await _cache.saveModels(fresh.where((m) => !m.isDeleted).toList());
        }
      }
      await loadScheduled();
      await loadNotifications();
      await checkAutoBackup();
    } catch (_) {
      // Due checks must never break the price list itself.
    } finally {
      _checkingDue = false;
      notifyListeners();
    }
  }

  Future<void> loadScheduled() async {
    try {
      scheduledPending = await _prices.listScheduled(role: role);
      final counts = await _prices.scheduledCounts(role: role);
      dueTodayCount = counts.today;
      dueNext7DaysCount = counts.next7Days;
    } catch (_) {
      scheduledPending = [];
      dueTodayCount = 0;
      dueNext7DaysCount = 0;
    }
    notifyListeners();
  }

  Future<List<ScheduledPrice>> scheduledFor(String modelId) async {
    try {
      return await _prices.listScheduled(modelId: modelId, role: role);
    } catch (_) {
      return [];
    }
  }

  Future<void> schedulePrice({
    required String modelId,
    required double dp,
    required double rp,
    required double mrp,
    required DateTime effectiveFrom,
    String note = '',
  }) async {
    await _prices.schedulePrice(
      modelId: modelId,
      dp: dp,
      rp: rp,
      mrp: mrp,
      effectiveFrom: effectiveFrom,
      note: note,
    );
    await loadScheduled();
  }

  Future<void> cancelScheduled(String id) async {
    await _prices.cancelScheduled(id, byName: profile?.name ?? '');
    await loadScheduled();
  }

  // ---------- Phase 2: Offers ----------
  Future<void> loadOffers() async {
    try {
      activeOffers = await _offers.fetchActiveOffers(role: role);
    } catch (_) {
      activeOffers = [];
    }
    notifyListeners();
  }

  Future<List<Offer>> allOffers({bool includeInactive = true}) async {
    try {
      return await _offers.fetchOffers(
          role: role, includeInactive: includeInactive);
    } catch (_) {
      return [];
    }
  }

  Future<void> addOffer(Offer offer) async {
    await _offers.addOffer(offer, byName: profile?.name ?? '');
    await loadOffers();
  }

  Future<void> updateOffer(Offer offer) async {
    await _offers.updateOffer(offer, byName: profile?.name ?? '');
    await loadOffers();
  }

  Future<void> deactivateOffer(String id) async {
    await _offers.deactivate(id, byName: profile?.name ?? '');
    await loadOffers();
  }

  Future<void> reactivateOffer(String id) async {
    await _offers.reactivate(id, byName: profile?.name ?? '');
    await loadOffers();
  }

  Future<void> deleteOffer(String id) async {
    await _offers.delete(id, byName: profile?.name ?? '');
    await loadOffers();
  }

  // ---------- Phase 2: Audit Log ----------
  Future<void> loadAuditLogs({
    String? action,
    String? userName,
    DateTime? from,
    DateTime? to,
  }) async {
    auditLogs = await _audit.fetchLogs(
      action: action,
      userName: userName,
      from: from,
      to: to,
    );
    notifyListeners();
  }

  // ---------- Phase 3: Stock ----------
  Future<void> refreshStock() async {
    if (!canSeeDp) {
      stockItems = [];
      stockSummary = const StockSummary();
      return;
    }
    try {
      stockItems = await _stock.fetchStock();
      stockSummary = StockSummary.fromItems(stockItems);
    } catch (_) {
      stockItems = [];
      stockSummary = const StockSummary();
    }
    notifyListeners();
  }

  /// Available (sellable) pieces of one model right now.
  Future<int> availableQty(String modelId) async {
    try {
      return await _stock.availableQty(modelId);
    } catch (_) {
      return 0;
    }
  }

  // ---------- Phase 3: Retailers + Orders ----------
  Future<void> refreshRetailers() async {
    try {
      retailers = await _orders.fetchRetailers();
    } catch (_) {
      retailers = [];
    }
    notifyListeners();
  }

  Future<void> refreshOrders() async {
    try {
      orders = await _orders.fetchOrders();
    } catch (_) {
      orders = [];
    }
    notifyListeners();
  }

  // ---------- Phase 3: Dues ----------
  Future<void> refreshDues() async {
    try {
      dues = await _dues.fetchDues();
      totalOutstanding = await _dues.totalOutstanding();
    } catch (_) {
      dues = [];
      totalOutstanding = 0;
    }
    notifyListeners();
  }

  /// One model by id (used when opening a model from a push tap).
  Future<PriceModel?> fetchModelById(String id) =>
      _prices.fetchModelById(id, role: role);

  // ---------- Notifications ----------
  void subscribeNotifications() {
    try {
      _notifications.subscribe(() {
        loadNotifications();
      });
    } catch (_) {}
  }

  Future<void> loadNotifications() async {
    try {
      notifications = await _notifications.fetchNotifications();
    } catch (_) {
      notifications = [];
    }
    notifyListeners();
  }

  Future<void> markNotificationRead(String id) async {
    try {
      await _notifications.markRead(id);
    } catch (_) {}
    notifications =
        notifications.map((n) => n.id == id ? n.copyWith(isRead: true) : n).toList();
    notifyListeners();
  }

  Future<void> markAllNotificationsRead() async {
    try {
      await _notifications.markAllRead();
    } catch (_) {}
    notifications =
        notifications.map((n) => n.copyWith(isRead: true)).toList();
    notifyListeners();
  }

  // ---------- Auto backup ----------
  Future<void> loadAutoBackupState() async {
    try {
      final s = await _autoBackup.loadSettings();
      autoBackupFrequency = s.frequency;
      lastAutoBackup = s.lastAuto;
    } catch (_) {}
    try {
      backupLogs = await _autoBackup.fetchBackupLogs();
    } catch (_) {
      backupLogs = [];
    }
    notifyListeners();
  }

  Future<void> setAutoBackupFrequency(String frequency) async {
    await _autoBackup.saveFrequency(frequency);
    autoBackupFrequency = frequency;
    notifyListeners();
  }

  /// Called by runDueChecks (guarded). Returns the file name, or null
  /// when no backup was due.
  Future<String?> checkAutoBackup() async {
    if (!canEdit) return null;
    try {
      final done = await _autoBackup.runAutoBackupIfDue(
        models: models.where((m) => !m.isDeleted).toList(),
        byName: profile?.name ?? '',
      );
      if (done != null) {
        await loadAutoBackupState();
      }
      return done;
    } catch (_) {
      return null;
    }
  }

  Future<String?> runAutoBackupNow() async {
    if (!canEdit) return null;
    final done = await _autoBackup.runAutoBackupIfDue(
      models: models.where((m) => !m.isDeleted).toList(),
      byName: profile?.name ?? '',
      force: true,
    );
    await loadAutoBackupState();
    return done;
  }

  Future<void> setSearch(String q) async {
    searchQuery = q;
    notifyListeners();
  }

  Future<void> setBrandFilter(String b) async {
    brandFilter = b;
    notifyListeners();
  }

  Future<void> setStatusFilter(String s) async {
    statusFilter = s;
    notifyListeners();
  }

  Future<PriceModel> addModel(PriceModel model) async {
    final created = await _prices.addModel(model, byName: profile?.name ?? '');
    await refresh();
    return created;
  }

  Future<void> updateModel(PriceModel oldM, PriceModel newM) async {
    await _prices.updateModel(oldM, newM, byName: profile?.name ?? '');
    await refresh();
  }

  Future<void> softDelete(String id) async {
    await _prices.softDelete(id, byName: profile?.name ?? '');
    await refresh();
  }

  Future<void> restore(String id) async {
    await _prices.restore(id, byName: profile?.name ?? '');
    await refresh();
  }

  Future<void> permanentDelete(String id) async {
    await _prices.permanentDelete(id, byName: profile?.name ?? '');
    await refresh();
  }

  Future<int> bulkEdit({
    required List<PriceModel> targets,
    required String applyTo,
    double amount = 0,
    double percent = 0,
  }) async {
    final n = await _prices.bulkEdit(
      models: targets,
      applyTo: applyTo,
      amount: amount,
      percent: percent,
      byName: profile?.name ?? '',
    );
    await refresh();
    return n;
  }

  Future<List<PriceHistory>> historyFor(String modelId) =>
      _prices.fetchHistory(modelId);

  Future<List<PriceHistory>> todayChanges() => _prices.fetchTodayChanges();

  Future<void> signOut() async {
    await _auth.signOut();
    profile = null;
    models = [];
    scheduledPending = [];
    notifications = [];
    backupLogs = [];
    activeOffers = [];
    auditLogs = [];
    stockItems = [];
    stockSummary = const StockSummary();
    retailers = [];
    orders = [];
    dues = [];
    totalOutstanding = 0;
    dueTodayCount = 0;
    dueNext7DaysCount = 0;
    lastConnectionCheck = null;
    connectionSource = 'জানা নেই';
    _lastDueCheck = null;
    notifyListeners();
  }
}
