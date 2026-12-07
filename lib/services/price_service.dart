import '../models/price_history.dart';
import '../models/price_model.dart';
import '../models/profile.dart';
import '../models/scheduled_price.dart';
import 'audit_service.dart';
import 'notification_service.dart';
import 'supabase_service.dart';

/// All price-book reads/writes against Supabase Postgres.
/// Retailers NEVER query the `models` table (it contains DP — RLS blocks
/// them). They read the `retailer_models` view (RP + MRP only) instead.
class PriceService {
  static const _table = 'models';
  static const _retailerView = 'retailer_models';

  Future<List<PriceModel>> fetchModels({
    required UserRole role,
    bool includeDeleted = false,
  }) async {
    final client = SupabaseService.client;
    if (role == UserRole.retailer) {
      final rows =
          await client.from(_retailerView).select().order('brand').order('model');
      return (rows as List)
          .map((e) =>
              PriceModel.fromRetailerJson(Map<String, dynamic>.from(e as Map)))
          .toList();
    }
    var query = client.from(_table).select().order('brand').order('model');
    final rows = await query;
    var list = (rows as List)
        .map((e) => PriceModel.fromJson(Map<String, dynamic>.from(e as Map)))
        .toList();
    if (!includeDeleted) {
      list = list.where((m) => !m.isDeleted).toList();
    }
    return list;
  }

  /// One model by id (used when opening a model from a push tap).
  /// Returns null when not found / not visible to this role.
  Future<PriceModel?> fetchModelById(String id, {required UserRole role}) async {
    try {
      final client = SupabaseService.client;
      final table = role == UserRole.retailer ? _retailerView : _table;
      final row = await client.from(table).select().eq('id', id).maybeSingle();
      if (row == null) return null;
      final map = Map<String, dynamic>.from(row as Map);
      return role == UserRole.retailer
          ? PriceModel.fromRetailerJson(map)
          : PriceModel.fromJson(map);
    } catch (_) {
      return null;
    }
  }

  Future<PriceModel> addModel(PriceModel model, {required String byName}) async {
    _validate(model);
    final row = await SupabaseService.client
        .from(_table)
        .insert({...model.toJson(), 'created_by': SupabaseService.client.auth.currentUser?.id})
        .select()
        .single();
    final created = PriceModel.fromJson(Map<String, dynamic>.from(row as Map));
    // First price is also history (old values null).
    await _insertHistory(null, created, byName: byName, reason: 'নতুন মডেল');
    await AuditService().log(
      action: 'model_add',
      entityType: 'model',
      entityId: created.id,
      userName: byName,
      details: {
        'brand': created.brand,
        'model': created.model,
        'variant': created.variant,
        'dp': created.dp,
        'rp': created.rp,
        'mrp': created.mrp,
      },
    );
    return created;
  }

  Future<PriceModel> updateModel(
    PriceModel oldModel,
    PriceModel newModel, {
    required String byName,
    String reason = '',
    bool notify = true,
  }) async {
    _validate(newModel);
    final row = await SupabaseService.client
        .from(_table)
        .update(newModel.toJson())
        .eq('id', newModel.id)
        .select()
        .single();
    final updated = PriceModel.fromJson(Map<String, dynamic>.from(row as Map));
    if (oldModel.dp != newModel.dp ||
        oldModel.rp != newModel.rp ||
        oldModel.mrp != newModel.mrp) {
      await _insertHistory(oldModel, updated, byName: byName, reason: reason);
      // Bulk edit is audited once (summary) by bulkEdit() below —
      // here each changed row is only a model_edit, and bulk rows
      // skip this log entirely (bulkEdit passes its own flag via
      // reason and logs once at the end).
      if (reason != 'বাল্ক এডিট') {
        await AuditService().log(
        action: 'model_edit',
        entityType: 'model',
        entityId: updated.id,
        userName: byName,
        details: {
          'brand': updated.brand,
          'model': updated.model,
          'variant': updated.variant,
          'old_dp': oldModel.dp,
          'old_rp': oldModel.rp,
          'old_mrp': oldModel.mrp,
          'new_dp': updated.dp,
          'new_rp': updated.rp,
          'new_mrp': updated.mrp,
          'reason': reason,
        },
        );
      }
      // One notification per change (retailer row has RP/MRP only).
      if (notify) {
        await NotificationService()
            .createPriceChange(oldModel, updated, byName: byName);
      }
    }
    return updated;
  }

  /// Soft delete (trash). Manager can do this; permanent delete is owner-only.
  Future<void> softDelete(String id, {String byName = ''}) async {
    await SupabaseService.client.from(_table).update({
      'is_deleted': true,
      'deleted_at': DateTime.now().toIso8601String(),
    }).eq('id', id);
    await AuditService().log(
      action: 'model_delete',
      entityType: 'model',
      entityId: id,
      userName: byName,
    );
  }

  Future<void> restore(String id, {String byName = ''}) async {
    await SupabaseService.client.from(_table).update({
      'is_deleted': false,
      'deleted_at': null,
    }).eq('id', id);
    await AuditService().log(
      action: 'model_restore',
      entityType: 'model',
      entityId: id,
      userName: byName,
    );
  }

  /// Permanent delete — owner only (enforced by RLS too).
  Future<void> permanentDelete(String id, {String byName = ''}) async {
    await SupabaseService.client.from(_table).delete().eq('id', id);
    await AuditService().log(
      action: 'model_permanent_delete',
      entityType: 'model',
      entityId: id,
      userName: byName,
    );
  }

  /// Bulk price edit: adjust DP/RP/MRP by [amount] or [percent].
  /// If [applyTo] is 'dp' / 'rp' / 'mrp' / 'all', only those fields move.
  /// Every changed row gets a history entry.
  Future<int> bulkEdit({
    required List<PriceModel> models,
    required String applyTo,
    double amount = 0,
    double percent = 0,
    required String byName,
  }) async {
    var changed = 0;
    for (final old in models) {
      double move(double v) {
        var next = v + amount;
        if (percent != 0) next = v * (1 + percent / 100);
        return next < 0 ? 0 : double.parse(next.toStringAsFixed(2));
      }

      final next = old.copyWith(
        dp: applyTo == 'dp' || applyTo == 'all' ? move(old.dp) : old.dp,
        rp: applyTo == 'rp' || applyTo == 'all' ? move(old.rp) : old.rp,
        mrp: applyTo == 'mrp' || applyTo == 'all' ? move(old.mrp) : old.mrp,
      );
      // Keep DP <= RP <= MRP after a bulk move; clamp RP/MRP upward if needed.
      final fixed = next.copyWith(
        rp: next.rp < next.dp ? next.dp : next.rp,
        mrp: next.mrp < next.rp ? next.rp : next.mrp,
      );
      // notify: false here — one summary notification below instead
      // of one row per model.
      await updateModel(old, fixed,
          byName: byName, reason: 'বাল্ক এডিট', notify: false);
      changed++;
    }
    if (changed > 0) {
      await NotificationService()
          .createBulkNotification(changed, byName: byName);
      await AuditService().log(
        action: 'bulk_edit',
        entityType: 'model',
        userName: byName,
        details: {
          'count': changed,
          'apply_to': applyTo,
          'amount': amount,
          'percent': percent,
        },
      );
    }
    return changed;
  }

  /// Upsert by Brand + Model + Variant. Returns 'new' or 'updated'.
  Future<String> upsertByKey(PriceModel model, {required String byName}) async {
    final existing = await SupabaseService.client
        .from(_table)
        .select()
        .eq('brand', model.brand)
        .eq('model', model.model)
        .eq('variant', model.variant)
        .eq('is_deleted', false)
        .maybeSingle();
    if (existing == null) {
      await addModel(model, byName: byName);
      return 'new';
    }
    final old = PriceModel.fromJson(Map<String, dynamic>.from(existing as Map));
    await updateModel(old, model.copyWith(id: old.id),
        byName: byName, reason: 'Import');
    return 'updated';
  }

  // ============================================================
  // Effective Date — scheduled prices (migration 002)
  // ============================================================
  static String _dateOnly(DateTime d) =>
      DateTime(d.year, d.month, d.day).toIso8601String().split('T').first;

  static void _validateScheduled(double dp, double rp, double mrp) {
    if (dp < 0 || rp < 0 || mrp < 0) {
      throw ArgumentError('দাম 0-এর কম হতে পারবে না');
    }
    if (!(dp <= rp && rp <= mrp)) {
      throw ArgumentError('DP, RP-র বেশি হতে পারবে না; RP, MRP-র বেশি হতে পারবে না');
    }
  }

  /// Save a future price. Does NOT touch the current price.
  Future<ScheduledPrice> schedulePrice({
    required String modelId,
    required double dp,
    required double rp,
    required double mrp,
    required DateTime effectiveFrom,
    String note = '',
  }) async {
    _validateScheduled(dp, rp, mrp);
    final row = await SupabaseService.client
        .from('scheduled_prices')
        .insert({
          'model_id': modelId,
          'dp': dp,
          'rp': rp,
          'mrp': mrp,
          'effective_from': _dateOnly(effectiveFrom),
          'note': note,
          'status': 'pending',
          'created_by': SupabaseService.client.auth.currentUser?.id,
        })
        .select()
        .single();
    return ScheduledPrice.fromJson(Map<String, dynamic>.from(row as Map));
  }

  /// Pending (+ optionally applied/cancelled) schedules for a model,
  /// or for all models when [modelId] is null. Retailers read the
  /// RP/MRP-only view.
  Future<List<ScheduledPrice>> listScheduled({
    String? modelId,
    UserRole role = UserRole.owner,
    bool includeApplied = false,
  }) async {
    final client = SupabaseService.client;
    if (role == UserRole.retailer) {
      var q = client.from('retailer_scheduled_prices').select();
      if (modelId != null) q = q.eq('model_id', modelId);
      final rows = await q.order('effective_from');
      return (rows as List)
          .map((e) => ScheduledPrice.fromRetailerJson(
              Map<String, dynamic>.from(e as Map)))
          .toList();
    }
    var q = client.from('scheduled_prices').select();
    if (modelId != null) q = q.eq('model_id', modelId);
    if (!includeApplied) q = q.eq('status', 'pending');
    final rows = await q.order('effective_from');
    return (rows as List)
        .map((e) => ScheduledPrice.fromJson(Map<String, dynamic>.from(e as Map)))
        .toList();
  }

  /// Cancel a pending schedule (owner/manager only, RLS enforced).
  Future<void> cancelScheduled(String id, {String byName = ''}) async {
    await SupabaseService.client
        .from('scheduled_prices')
        .update({'status': 'cancelled'})
        .eq('id', id)
        .eq('status', 'pending');
    await AuditService().log(
      action: 'scheduled_cancel',
      entityType: 'scheduled_price',
      entityId: id,
      userName: byName,
    );
  }

  /// How many pending prices become effective today / in the next 7 days.
  Future<({int today, int next7Days})> scheduledCounts({
    UserRole role = UserRole.owner,
  }) async {
    final list = await listScheduled(role: role);
    var today = 0;
    var next7 = 0;
    final now = DateTime.now();
    final d = DateTime(now.year, now.month, now.day);
    for (final s in list) {
      final diff = s.effectiveFrom.difference(d).inDays;
      if (diff == 0) today++;
      if (diff >= 0 && diff <= 7) next7++;
    }
    return (today: today, next7Days: next7);
  }

  /// Apply every pending schedule whose effective_from <= today.
  /// Each row is applied ONCE: the status is flipped to 'applied'
  /// (only if still 'pending') before the price is written, so a
  /// second call can never apply it again. The old price is saved
  /// to price_history with reason 'কার্যকর তারিখ'.
  /// Returns the number of prices applied.
  Future<int> applyDueScheduled({required String byName}) async {
    final todayStr = _dateOnly(DateTime.now());
    final rows = await SupabaseService.client
        .from('scheduled_prices')
        .select()
        .eq('status', 'pending')
        .lte('effective_from', todayStr)
        .order('effective_from');
    var applied = 0;
    for (final raw in (rows as List)) {
      final sched =
          ScheduledPrice.fromJson(Map<String, dynamic>.from(raw as Map));
      // Claim the row first — if someone else already applied it,
      // the update returns no rows and we skip it.
      final claimed = await SupabaseService.client
          .from('scheduled_prices')
          .update({'status': 'applied'})
          .eq('id', sched.id)
          .eq('status', 'pending')
          .select();
      if ((claimed as List).isEmpty) continue;
      final modelRow = await SupabaseService.client
          .from(_table)
          .select()
          .eq('id', sched.modelId)
          .maybeSingle();
      if (modelRow == null) continue;
      final old =
          PriceModel.fromJson(Map<String, dynamic>.from(modelRow as Map));
      if (old.isDeleted) continue;
      final updated = old.copyWith(dp: sched.dp, rp: sched.rp, mrp: sched.mrp);
      await updateModel(old, updated,
          byName: byName, reason: 'কার্যকর তারিখ', notify: false);
      await NotificationService()
          .createScheduledApplied(updated, byName: byName);
      await AuditService().log(
        action: 'scheduled_apply',
        entityType: 'scheduled_price',
        entityId: sched.id,
        userName: byName,
        details: {
          'brand': updated.brand,
          'model': updated.model,
          'variant': updated.variant,
          'new_dp': updated.dp,
          'new_rp': updated.rp,
          'new_mrp': updated.mrp,
          'effective_from': sched.effectiveFrom.toIso8601String().split('T').first,
        },
      );
      applied++;
    }
    return applied;
  }

  Future<List<PriceHistory>> fetchHistory(String modelId) async {
    final rows = await SupabaseService.client
        .from('price_history')
        .select()
        .eq('model_id', modelId)
        .order('created_at', ascending: false);
    return (rows as List)
        .map((e) => PriceHistory.fromJson(Map<String, dynamic>.from(e as Map)))
        .toList();
  }

  Future<List<PriceHistory>> fetchTodayChanges() async {
    final today = DateTime.now();
    final start = DateTime(today.year, today.month, today.day).toIso8601String();
    final rows = await SupabaseService.client
        .from('price_history')
        .select()
        .gte('created_at', start)
        .order('created_at', ascending: false);
    return (rows as List)
        .map((e) => PriceHistory.fromJson(Map<String, dynamic>.from(e as Map)))
        .toList();
  }

  Future<List<ImportLog>> fetchImportLogs() async {
    final rows = await SupabaseService.client
        .from('import_logs')
        .select()
        .order('created_at', ascending: false)
        .limit(50);
    return (rows as List)
        .map((e) => ImportLog.fromJson(Map<String, dynamic>.from(e as Map)))
        .toList();
  }

  Future<void> saveImportLog({
    required String fileName,
    required String brand,
    required int totalRows,
    required int newCount,
    required int updatedCount,
    required List<String> errors,
  }) async {
    await SupabaseService.client.from('import_logs').insert({
      'file_name': fileName,
      'brand': brand,
      'total_rows': totalRows,
      'new_count': newCount,
      'updated_count': updatedCount,
      'error_count': errors.length,
      'errors': errors,
      'imported_by': SupabaseService.client.auth.currentUser?.id,
    });
  }

  Future<void> _insertHistory(
    PriceModel? old,
    PriceModel next, {
    required String byName,
    String reason = '',
  }) async {
    await SupabaseService.client.from('price_history').insert({
      'model_id': next.id,
      'brand': next.brand,
      'model': next.model,
      'variant': next.variant,
      'old_dp': old?.dp,
      'old_rp': old?.rp,
      'old_mrp': old?.mrp,
      'new_dp': next.dp,
      'new_rp': next.rp,
      'new_mrp': next.mrp,
      'changed_by': SupabaseService.client.auth.currentUser?.id,
      'changed_by_name': byName,
      'reason': reason,
    });
  }

  static void _validate(PriceModel m) {
    if (m.brand.isEmpty) throw ArgumentError('ব্র্যান্ড দিতে হবে');
    if (m.model.isEmpty) throw ArgumentError('মডেলের নাম দিতে হবে');
    if (m.dp < 0 || m.rp < 0 || m.mrp < 0) {
      throw ArgumentError('দাম 0-এর কম হতে পারবে না');
    }
    if (!(m.dp <= m.rp && m.rp <= m.mrp)) {
      throw ArgumentError('DP, RP-র বেশি হতে পারবে না; RP, MRP-র বেশি হতে পারবে না');
    }
  }
}
