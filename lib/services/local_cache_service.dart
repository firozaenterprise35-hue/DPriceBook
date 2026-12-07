import 'dart:convert';
import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart';
import '../models/price_model.dart';

/// Offline cache (sqflite). The price list stays viewable with no network;
/// when online, Supabase is the source of truth and the cache is refreshed.
class LocalCacheService {
  static const _dbName = 'pricebook_cache.db';
  static const _table = 'cached_models';
  Database? _db;

  Future<Database> get _database async {
    if (_db != null) return _db!;
    final dir = await getDatabasesPath();
    _db = await openDatabase(
      p.join(dir, _dbName),
      version: 1,
      onCreate: (db, _) async {
        await db.execute('''
          CREATE TABLE $_table (
            id TEXT PRIMARY KEY,
            json TEXT NOT NULL,
            updated_at INTEGER NOT NULL
          )
        ''');
        await db.execute('''
          CREATE TABLE meta (key TEXT PRIMARY KEY, value TEXT NOT NULL)
        ''');
      },
    );
    return _db!;
  }

  Future<void> saveModels(List<PriceModel> models) async {
    final db = await _database;
    final batch = db.batch();
    await db.delete(_table);
    final now = DateTime.now().millisecondsSinceEpoch;
    for (final m in models) {
      batch.insert(_table, {
        'id': m.id,
        'json': jsonEncode(m.toJson(includeId: true)),
        'updated_at': now,
      });
    }
    await batch.commit(noResult: true);
    await setMeta('last_sync', DateTime.now().toIso8601String());
  }

  Future<List<PriceModel>> loadCachedModels() async {
    final db = await _database;
    final rows = await db.query(_table, orderBy: 'json');
    return rows.map((r) {
      final map = jsonDecode(r['json'] as String) as Map<String, dynamic>;
      return PriceModel.fromJson(map);
    }).toList();
  }

  Future<void> setMeta(String key, String value) async {
    final db = await _database;
    await db.insert('meta', {'key': key, 'value': value},
        conflictAlgorithm: ConflictAlgorithm.replace);
  }

  Future<String?> getMeta(String key) async {
    final db = await _database;
    final rows =
        await db.query('meta', where: 'key = ?', whereArgs: [key], limit: 1);
    if (rows.isEmpty) return null;
    return rows.first['value'] as String?;
  }

  Future<DateTime?> get lastSync async {
    final s = await getMeta('last_sync');
    return s == null ? null : DateTime.tryParse(s);
  }

  Future<void> clear() async {
    final db = await _database;
    await db.delete(_table);
    await db.delete('meta');
  }
}
