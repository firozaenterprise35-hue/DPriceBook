import 'dart:convert';
import 'dart:io';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';
import '../models/price_model.dart';
import 'local_cache_service.dart';

/// Backup & restore.
///
/// 1. Supabase Postgres IS the cloud backup — every model lives there.
/// 2. This screen adds a device backup: a JSON file with all models
///    (+ export date, app version) that can be shared, saved, and
///    restored later. Restore shows a preview (counts) and asks for
///    confirmation before touching Supabase.
/// 3. Last-backup time is stored in the local cache (meta table) and
///    shown on the Backup screen with a reminder if it is old.
class BackupService {
  final LocalCacheService _cache = LocalCacheService();

  static const appVersion = '1.3.1';

  Map<String, dynamic> buildBackupJson(List<PriceModel> models) {
    return {
      'app': 'Firoza PriceBook',
      'version': appVersion,
      'exported_at': DateTime.now().toIso8601String(),
      'count': models.length,
      'models': models.map((m) => m.toJson(includeId: true)).toList(),
    };
  }

  Future<File> writeBackupFile(List<PriceModel> models) async {
    final dir = await getApplicationDocumentsDirectory();
    final name =
        'PriceBook_Backup_${DateTime.now().toIso8601String().split('T').first}.json';
    final file = File('${dir.path}/$name');
    await file.writeAsString(
        const JsonEncoder.withIndent('  ').convert(buildBackupJson(models)));
    await _cache.setMeta('last_backup', DateTime.now().toIso8601String());
    return file;
  }

  Future<void> shareBackupFile(File file) async {
    await Share.shareXFiles([XFile(file.path)], subject: 'Firoza PriceBook Backup');
  }

  Future<DateTime?> get lastBackup async {
    final s = await _cache.getMeta('last_backup');
    return s == null ? null : DateTime.tryParse(s);
  }

  Future<bool> get isBackupOld async {
    final last = await lastBackup;
    if (last == null) return true;
    return DateTime.now().difference(last).inDays >= 7;
  }

  /// Parse a backup file. Throws a readable error when the file is bad.
  List<PriceModel> parseBackupFile(String contents) {
    final decoded = jsonDecode(contents);
    if (decoded is! Map<String, dynamic>) {
      throw const FormatException('ব্যাকআপ ফাইলটি সঠিক JSON নয়');
    }
    final list = decoded['models'];
    if (list is! List) {
      throw const FormatException('ব্যাকআপ ফাইলে models পাওয়া যায়নি');
    }
    return list
        .map((e) => PriceModel.fromJson(Map<String, dynamic>.from(e as Map)))
        .toList();
  }

  /// Restore steps (the screen calls this after the user confirms):
  ///  1. parseBackupFile() → preview counts
  ///  2. for each model: upsert by Brand+Model+Variant into Supabase
  ///     (PriceService.upsertByKey) — existing rows are updated, new
  ///     rows are added, nothing else is deleted.
  ///  3. refresh the local cache.
  /// This method only validates + counts; the actual upsert loop lives
  /// in the Backup screen so progress can be shown row by row.
  ({int total, int valid, List<String> errors}) previewRestore(String contents) {
    final errors = <String>[];
    List<PriceModel> models;
    try {
      models = parseBackupFile(contents);
    } catch (e) {
      return (total: 0, valid: 0, errors: [e.toString()]);
    }
    final valid = <PriceModel>[];
    for (var i = 0; i < models.length; i++) {
      final m = models[i];
      if (m.brand.isEmpty || m.model.isEmpty) {
        errors.add('লাইন ${i + 1}: ব্র্যান্ড বা মডেল খালি');
      } else if (!(m.dp <= m.rp && m.rp <= m.mrp)) {
        errors.add('লাইন ${i + 1}: ${m.model} — DP <= RP <= MRP নয়');
      } else {
        valid.add(m);
      }
    }
    return (total: models.length, valid: valid.length, errors: errors);
  }
}
