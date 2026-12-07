import '../models/audit_log.dart';
import 'supabase_service.dart';

/// Full audit log (public.audit_logs).
///
/// Writes WHO did WHAT — login, delete, export, backup/restore,
/// role change, scheduled apply. This is separate from price_history
/// (old/new prices) and import_logs (file counts): those keep their
/// own logic and are NOT duplicated here.
///
/// Best-effort by design: an audit write must NEVER break the action
/// it records, so every failure is swallowed. It also never reads
/// anything — one insert per call.
class AuditService {
  static const _table = 'audit_logs';

  /// Read audit logs (owner sees all; manager sees own + price-related
  /// rows — both enforced by RLS, so the app just filters for display).
  Future<List<AuditLog>> fetchLogs({
    int limit = 100,
    String? action,
    String? userName,
    DateTime? from,
    DateTime? to,
  }) async {
    try {
      var q = SupabaseService.client.from(_table).select();
      if (action != null && action.isNotEmpty) q = q.eq('action', action);
      if (from != null) {
        q = q.gte(
            'created_at', DateTime(from.year, from.month, from.day).toIso8601String());
      }
      if (to != null) {
        final end = DateTime(to.year, to.month, to.day, 23, 59, 59);
        q = q.lte('created_at', end.toIso8601String());
      }
      final rows = await q.order('created_at', ascending: false).limit(limit);
      var list = (rows as List)
          .map((e) => AuditLog.fromJson(Map<String, dynamic>.from(e as Map)))
          .toList();
      if (userName != null && userName.trim().isNotEmpty) {
        final needle = userName.trim().toLowerCase();
        list = list
            .where((l) => l.userName.toLowerCase().contains(needle))
            .toList();
      }
      return list;
    } catch (_) {
      return [];
    }
  }

  Future<void> log({
    required String action,
    String entityType = '-',
    String entityId = '',
    Map<String, dynamic> details = const {},
    String userName = '',
  }) async {
    try {
      final user = SupabaseService.client.auth.currentUser;
      if (user == null) return;
      await SupabaseService.client.from(_table).insert({
        'user_id': user.id,
        'user_name': userName,
        'action': action,
        'entity_type': entityType,
        'entity_id': entityId,
        'details': details,
      });
    } catch (_) {
      // Audit must never break the action it records.
    }
  }
}
