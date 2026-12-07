import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../models/app_notification.dart';
import '../models/price_model.dart';
import 'supabase_service.dart';

/// In-app notifications (Supabase table) + local notifications.
///
/// Privacy rule (enforced here, not just in the UI):
///  - the RETAILER row of a price-change notification contains RP/MRP
///    only — NEVER DP.
///  - the STAFF row (role_target 'manager', visible to manager + owner
///    via RLS) may include DP.
/// FCM push is NOT in this file — there are no Firebase credentials.
/// Until FCM is set up (README: "FCM পরে যোগ করা"), notifications
/// work in-app (Realtime refresh) + as local notifications while the
/// app is running.
class NotificationService {
  static const _table = 'notifications';

  SupabaseClient get _client => SupabaseService.client;

  Future<List<AppNotification>> fetchNotifications({int limit = 100}) async {
    final rows = await _client
        .from(_table)
        .select()
        .order('created_at', ascending: false)
        .limit(limit);
    return (rows as List)
        .map((e) => AppNotification.fromJson(Map<String, dynamic>.from(e as Map)))
        .toList();
  }

  Future<int> unreadCount() async {
    final list = await fetchNotifications(limit: 200);
    return list.where((n) => !n.isRead).length;
  }

  /// Realtime: reload the list whenever any notification row changes.
  RealtimeChannel subscribe(void Function() onChange) {
    return _client
        .channel('public:notifications')
        .onPostgresChanges(
          event: PostgresChangeEvent.all,
          schema: 'public',
          table: _table,
          callback: (_) => onChange(),
        )
        .subscribe();
  }

  Future<void> markRead(String id) async {
    await _client.from(_table).update({'is_read': true}).eq('id', id);
  }

  Future<void> markAllRead() async {
    final user = _client.auth.currentUser;
    if (user == null) return;
    // Only rows this user can see are updated (RLS enforces the rest).
    await _client
        .from(_table)
        .update({'is_read': true})
        .eq('is_read', false)
        .or('user_id.eq.${user.id},role_target.eq.all');
  }

  Future<void> create({
    required String title,
    required String body,
    required String roleTarget,
    String type = 'price_change',
    String? modelId,
    String? userId,
  }) async {
    await _client.from(_table).insert({
      'user_id': userId,
      'role_target': roleTarget,
      'title': title,
      'body': body,
      'model_id': modelId,
      'type': type,
      'is_read': false,
    });
  }

  static String _fmt(double v) =>
      v % 1 == 0 ? v.toInt().toString() : v.toString();

  /// Price change: TWO rows — retailer (RP/MRP only) + staff (DP too).
  /// Also shows a local notification on this device.
  Future<void> createPriceChange(
    PriceModel oldM,
    PriceModel newM, {
    required String byName,
  }) async {
    final label = '${newM.brand} ${newM.model}'
        '${newM.variant.isEmpty ? '' : ' (${newM.variant})'}';
    final who = byName.isEmpty ? '' : ' — $byName';
    try {
      await _client.from(_table).insert([
        {
          'role_target': 'retailer',
          'title': 'দাম বদলেছে: $label',
          'body': 'RP ${_fmt(oldM.rp)} → ${_fmt(newM.rp)}, '
              'MRP ${_fmt(oldM.mrp)} → ${_fmt(newM.mrp)}$who',
          'model_id': newM.id,
          'type': 'price_change',
        },
        {
          'role_target': 'manager',
          'title': 'দাম বদলেছে: $label',
          'body': 'DP ${_fmt(oldM.dp)} → ${_fmt(newM.dp)}, '
              'RP ${_fmt(oldM.rp)} → ${_fmt(newM.rp)}, '
              'MRP ${_fmt(oldM.mrp)} → ${_fmt(newM.mrp)}$who',
          'model_id': newM.id,
          'type': 'price_change',
        },
      ]);
    } catch (_) {
      // Notifications must never break the price change itself.
    }
    await LocalNotificationService.instance.show(
      title: 'দাম বদলেছে: $label',
      body: 'RP ${_fmt(oldM.rp)} → ${_fmt(newM.rp)}, '
          'MRP ${_fmt(oldM.mrp)} → ${_fmt(newM.mrp)}',
      payload: newM.id,
    );
  }

  /// One summary row per bulk edit (not one row per model).
  Future<void> createBulkNotification(int count, {required String byName}) async {
    final who = byName.isEmpty ? '' : ' — $byName';
    try {
      await create(
        title: 'বাল্ক এডিট: $count মডেলের দাম বদলেছে',
        body: 'বাল্ক এডিটে $count মডেলের দাম বদলানো হয়েছে$who। '
            'বিস্তারিত দাম প্রাইস লিস্টে দেখুন।',
        roleTarget: 'all',
        type: 'price_change',
      );
    } catch (_) {}
  }

  Future<void> createImportNotification({
    required String fileName,
    required int newCount,
    required int updatedCount,
    required int scheduledCount,
    required String byName,
  }) async {
    final who = byName.isEmpty ? '' : ' — $byName';
    try {
      await create(
        title: 'Import শেষ: $fileName',
        body: '$newCount নতুন, $updatedCount আপডেট'
            '${scheduledCount > 0 ? ', $scheduledCount কার্যকর তারিখে রাখা হয়েছে' : ''}$who',
        roleTarget: 'manager',
        type: 'import',
      );
    } catch (_) {}
  }

  /// A scheduled price just became live.
  Future<void> createScheduledApplied(
    PriceModel model, {
    required String byName,
  }) async {
    final label = '${model.brand} ${model.model}'
        '${model.variant.isEmpty ? '' : ' (${model.variant})'}';
    try {
      await _client.from(_table).insert([
        {
          'role_target': 'retailer',
          'title': 'নতুন দাম কার্যকর: $label',
          'body': 'RP ${_fmt(model.rp)}, MRP ${_fmt(model.mrp)} — আজ থেকে কার্যকর।',
          'model_id': model.id,
          'type': 'scheduled_applied',
        },
        {
          'role_target': 'manager',
          'title': 'নতুন দাম কার্যকর: $label',
          'body': 'DP ${_fmt(model.dp)}, RP ${_fmt(model.rp)}, '
              'MRP ${_fmt(model.mrp)} — কার্যকর তারিখে চালু হয়েছে।',
          'model_id': model.id,
          'type': 'scheduled_applied',
        },
      ]);
    } catch (_) {}
    await LocalNotificationService.instance.show(
      title: 'নতুন দাম কার্যকর: $label',
      body: 'RP ${_fmt(model.rp)}, MRP ${_fmt(model.mrp)}',
      payload: model.id,
    );
  }

  Future<void> createBackupNotification({
    required bool success,
    required String fileName,
    String error = '',
  }) async {
    try {
      await create(
        title: success ? 'অটো ব্যাকআপ হয়েছে' : 'অটো ব্যাকআপ হয়নি',
        body: success
            ? 'ব্যাকআপ ফাইল: $fileName'
            : 'ব্যাকআপ হয়নি: $fileName'
                '${error.isEmpty ? '' : ' — $error'}',
        roleTarget: 'manager',
        type: 'backup',
      );
    } catch (_) {}
  }
}

/// Local (on-device) notifications. Works while the app is running
/// and for scheduled-apply events checked at app start — no server
/// or Firebase needed. Android 13+ asks for permission at first use.
class LocalNotificationService {
  LocalNotificationService._();
  static final LocalNotificationService instance =
      LocalNotificationService._();

  final FlutterLocalNotificationsPlugin _plugin =
      FlutterLocalNotificationsPlugin();
  bool _ready = false;
  void Function(String? payload)? onTap;

  Future<void> init({void Function(String? payload)? onNotificationTap}) async {
    onTap = onNotificationTap;
    try {
      const android = AndroidInitializationSettings('@mipmap/ic_launcher');
      const ios = DarwinInitializationSettings(
        requestAlertPermission: true,
        requestBadgePermission: true,
        requestSoundPermission: true,
      );
      await _plugin.initialize(
        const InitializationSettings(android: android, iOS: ios),
        onDidReceiveNotificationResponse: (r) => onTap?.call(r.payload),
      );
      await _plugin
          .resolvePlatformSpecificImplementation<
              AndroidFlutterLocalNotificationsPlugin>()
          ?.requestNotificationsPermission();
      _ready = true;
    } catch (_) {
      _ready = false;
    }
  }

  Future<void> show({
    required String title,
    required String body,
    String? payload,
  }) async {
    if (!_ready) return;
    try {
      await _plugin.show(
        DateTime.now().millisecondsSinceEpoch ~/ 1000,
        title,
        body,
        const NotificationDetails(
          android: AndroidNotificationDetails(
            'pricebook_channel',
            'দামের নোটিফিকেশন',
            channelDescription: 'দাম বদল, কার্যকর তারিখ ও ব্যাকআপের খবর',
            importance: Importance.defaultImportance,
            priority: Priority.defaultPriority,
          ),
          iOS: DarwinNotificationDetails(),
        ),
        payload: payload,
      );
    } catch (_) {}
  }
}
