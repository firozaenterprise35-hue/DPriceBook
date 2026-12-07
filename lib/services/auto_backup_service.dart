import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:flutter/widgets.dart';
import 'package:path_provider/path_provider.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:workmanager/workmanager.dart';
import '../models/backup_log.dart';
import '../models/price_model.dart';
import 'audit_service.dart';
import 'auth_service.dart';
import 'backup_service.dart';
import 'local_cache_service.dart';
import 'notification_service.dart';
import 'price_service.dart';
import 'supabase_service.dart';

/// Auto backup.
///
/// Settings live in the signed-in user's `profiles` row
/// (auto_backup_frequency: daily | weekly | off, default weekly;
/// last_auto_backup_at) with a local-cache fallback, so the setting
/// survives even before the migration is run.
///
/// Reliable path: checked at app start + dashboard refresh.
/// Background path: Workmanager periodic task (Android) calls the same
/// logic — but a background isolate has no signed-in session guarantee,
/// so if there is no session it simply returns false and the next
/// app start does the backup. iOS background execution is limited by
/// the OS, so the start-up check is the reliable path on iPhone too.
///
/// Auto backup NEVER deletes user data — it only creates backup files
/// and prunes its own old copies (keeps the last 5 in Storage).
class AutoBackupService {
  static const bucket = 'pricebook-backups';
  static const backgroundTaskName = 'autoBackup';
  static const _uniqueName = 'pricebook-auto-backup';
  static const keepLast = 5;

  final LocalCacheService _cache = LocalCacheService();
  final BackupService _backup = BackupService();
  final NotificationService _notifications = NotificationService();

  SupabaseClient get _client => SupabaseService.client;

  /// Load settings: Supabase profile first, local cache as fallback.
  Future<({String frequency, DateTime? lastAuto})> loadSettings() async {
    var frequency = 'weekly';
    DateTime? lastAuto;
    try {
      final user = _client.auth.currentUser;
      if (user != null) {
        final row = await _client
            .from('profiles')
            .select('auto_backup_frequency, last_auto_backup_at')
            .eq('id', user.id)
            .maybeSingle();
        if (row != null) {
          final f = (row as Map)['auto_backup_frequency']?.toString();
          if (f == 'daily' || f == 'weekly' || f == 'off') frequency = f;
          final l = (row as Map)['last_auto_backup_at']?.toString();
          lastAuto = l == null ? null : DateTime.tryParse(l);
        }
      }
    } catch (_) {
      // Migration not run yet, or offline — fall back to local cache.
    }
    if (lastAuto == null) {
      final cachedFreq = await _cache.getMeta('auto_backup_frequency');
      if (cachedFreq == 'daily' || cachedFreq == 'weekly' || cachedFreq == 'off') {
        frequency = cachedFreq;
      }
      final cachedLast = await _cache.getMeta('last_auto_backup_at');
      lastAuto =
          cachedLast == null ? null : DateTime.tryParse(cachedLast);
    }
    return (frequency: frequency, lastAuto: lastAuto);
  }

  Future<void> saveFrequency(String frequency) async {
    if (frequency != 'daily' && frequency != 'weekly' && frequency != 'off') {
      throw ArgumentError('ফ্রিকোয়েন্সি daily / weekly / off হতে হবে');
    }
    await _cache.setMeta('auto_backup_frequency', frequency);
    try {
      final user = _client.auth.currentUser;
      if (user != null) {
        await _client.from('profiles').update(
          {'auto_backup_frequency': frequency},
        ).eq('id', user.id);
      }
    } catch (_) {
      // Offline or migration not run — local setting still saved above.
    }
    if (frequency == 'off') {
      await cancelBackgroundTask();
    } else {
      await registerBackgroundTask();
    }
  }

  DateTime? nextDue(DateTime? lastAuto, String frequency) {
    if (frequency == 'off') return null;
    if (lastAuto == null) return DateTime.now();
    return lastAuto.add(Duration(days: frequency == 'daily' ? 1 : 7));
  }

  bool isDue(DateTime? lastAuto, String frequency, {DateTime? now}) {
    if (frequency == 'off') return false;
    final due = nextDue(lastAuto, frequency,);
    if (due == null) return false;
    return !(now ?? DateTime.now()).isBefore(due);
  }

  Future<void> _saveLastAuto(DateTime when) async {
    await _cache.setMeta('last_auto_backup_at', when.toIso8601String());
    await _cache.setMeta('last_backup', when.toIso8601String());
    try {
      final user = _client.auth.currentUser;
      if (user != null) {
        await _client.from('profiles').update(
          {'last_auto_backup_at': when.toIso8601String()},
        ).eq('id', user.id);
      }
    } catch (_) {}
  }

  Future<void> _insertLog({
    required String fileName,
    required String storagePath,
    required int modelCount,
    required int sizeBytes,
    required String status,
    String error = '',
  }) async {
    try {
      await _client.from('backup_logs').insert({
        'user_id': _client.auth.currentUser?.id,
        'backup_type': 'auto',
        'file_name': fileName,
        'storage_path': storagePath,
        'model_count': modelCount,
        'size_bytes': sizeBytes,
        'status': status,
        'error': error,
      });
    } catch (_) {
      // Log table missing (migration not run) — backup file still exists.
    }
  }

  /// Prune Storage copies older than the newest [keepLast].
  Future<void> _pruneStorage() async {
    try {
      final files = await _client.storage.from(bucket).list();
      final backups = files
          .where((f) => f.name.startsWith('PriceBook_AutoBackup_'))
          .toList()
        ..sort((a, b) => b.name.compareTo(a.name));
      if (backups.length > keepLast) {
        final old = backups.sublist(keepLast).map((f) => f.name).toList();
        await _client.storage.from(bucket).remove(old);
      }
    } catch (_) {}
  }

  /// Do one auto backup now. Returns the file name on success, or
  /// null when it was not due (and [force] is false).
  /// Throws nothing — failures are logged + notified, never crash.
  Future<String?> runAutoBackupIfDue({
    required List<PriceModel> models,
    required String byName,
    bool force = false,
  }) async {
    final settings = await loadSettings();
    if (!force && !isDue(settings.lastAuto, settings.frequency)) {
      return null;
    }
    final now = DateTime.now();
    final date = now.toIso8601String().split('T').first;
    final fileName = 'PriceBook_AutoBackup_$date.json';
    final json = _backup.buildBackupJson(models);
    final bytes = Uint8List.fromList(
        const JsonEncoder.withIndent('  ').convert(json).codeUnits);
    var storagePath = '';
    var error = '';
    try {
      final dir = await getApplicationDocumentsDirectory();
      final file = File('${dir.path}/$fileName');
      await file.writeAsBytes(bytes);
    } catch (e) {
      error = 'লোকাল ফাইল লেখা যায়নি: $e';
    }
    if (error.isEmpty) {
      try {
        await _client.storage.from(bucket).uploadBinary(
              fileName,
              bytes,
              fileOptions: const FileOptions(
                contentType: 'application/json',
                upsert: true,
              ),
            );
        storagePath = '$bucket/$fileName';
        await _pruneStorage();
      } catch (e) {
        // Bucket missing / offline: local copy still exists.
        error = 'Storage-এ আপলোড হয়নি: $e';
      }
    }
    final ok = error.isEmpty;
    await _insertLog(
      fileName: fileName,
      storagePath: storagePath,
      modelCount: models.length,
      sizeBytes: bytes.length,
      status: ok ? 'success' : 'failed',
      error: error,
    );
    await AuditService().log(
      action: 'backup',
      entityType: 'backup',
      entityId: fileName,
      userName: byName,
      details: {
        'backup_type': 'auto',
        'file_name': fileName,
        'models': models.length,
        'status': ok ? 'success' : 'failed',
        'error': error,
      },
    );
    if (ok) {
      await _saveLastAuto(now);
    }
    await _notifications.createBackupNotification(
      success: ok,
      fileName: fileName,
      error: error,
    );
    if (!ok) {
      await LocalNotificationService.instance.show(
        title: 'অটো ব্যাকআপ হয়নি',
        body: error.isEmpty ? fileName : error,
      );
    }
    return ok ? fileName : null;
  }

  /// Called from the Workmanager background isolate. Returns false
  /// when there is no signed-in session or nothing is due.
  Future<bool> runBackgroundBackup() async {
    try {
      if (_client.auth.currentUser == null) return false;
      final profile = await AuthService().fetchProfile();
      final role = profile?.role.name ?? 'retailer';
      if (role == 'retailer') return false;
      final models =
          await PriceService().fetchModels(role: profile!.role);
      final done = await runAutoBackupIfDue(
        models: models,
        byName: profile.name,
      );
      return done != null;
    } catch (_) {
      return false;
    }
  }

  Future<List<BackupLog>> fetchBackupLogs({int limit = 10}) async {
    try {
      final rows = await _client
          .from('backup_logs')
          .select()
          .order('created_at', ascending: false)
          .limit(limit);
      return (rows as List)
          .map((e) => BackupLog.fromJson(Map<String, dynamic>.from(e as Map)))
          .toList();
    } catch (_) {
      return [];
    }
  }

  Future<void> registerBackgroundTask() async {
    try {
      await Workmanager().registerPeriodicTask(
        _uniqueName,
        backgroundTaskName,
        frequency: const Duration(days: 1),
        existingWorkPolicy: ExistingWorkPolicy.replace,
        constraints: Constraints(networkType: NetworkType.connected),
        backoffPolicy: BackoffPolicy.linear,
        backoffPolicyDelay: const Duration(minutes: 15),
      );
    } catch (_) {}
  }

  Future<void> cancelBackgroundTask() async {
    try {
      await Workmanager().cancelByUniqueName(_uniqueName);
    } catch (_) {}
  }
}

/// Top-level Workmanager callback (must be top-level for the
/// background isolate). Registered from main().
@pragma('vm:entry-point')
void autoBackupCallbackDispatcher() {
  Workmanager().executeTask((task, inputData) async {
    if (task == AutoBackupService.backgroundTaskName) {
      try {
        WidgetsFlutterBinding.ensureInitialized();
        await SupabaseService.init();
        return await AutoBackupService().runBackgroundBackup();
      } catch (_) {
        return false;
      }
    }
    return false;
  });
}
