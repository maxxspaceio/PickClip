import 'dart:convert';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:sqflite/sqflite.dart';

import '../models/clip_item.dart';
import 'local_store.dart';

/// SQLite-backed local cache. Each item is stored as a full JSON row in the
/// `data` column; `updated_at` / `deleted_at` are indexed for ordering and
/// tombstone filtering. The legacy JSON file cache is imported once on first
/// open and then left untouched as a backup.
class SqliteLocalStore implements LocalStore {
  SqliteLocalStore._(this._db, this._jsonFallback);

  final Database _db;
  final JsonLocalStore? _jsonFallback;

  static const _table = 'items';

  /// Opens (or creates) the database. [factory] defaults to sqflite's native
  /// factory; pass `databaseFactoryFfi` on desktop. [databasePath] overrides
  /// the documents directory (used by tests with `:memory:`).
  static Future<SqliteLocalStore> open({
    DatabaseFactory? factory,
    String? databasePath,
    JsonLocalStore? jsonFallback,
  }) async {
    final f = factory ?? databaseFactory;
    final path = databasePath == ':memory:'
        ? ':memory:'
        : p.join(
            databasePath ??
                (await getApplicationDocumentsDirectory()).path,
            'weaveclip.db',
          );
    final db = await f.openDatabase(
      path,
      options: OpenDatabaseOptions(
        version: 1,
        onCreate: (db, version) async {
          await db.execute('''
            CREATE TABLE $_table (
              id TEXT PRIMARY KEY,
              data TEXT NOT NULL,
              updated_at INTEGER NOT NULL,
              deleted_at INTEGER
            )
          ''');
          await db.execute(
              'CREATE INDEX idx_items_updated ON $_table(updated_at DESC)');
        },
      ),
    );
    final store = SqliteLocalStore._(db, jsonFallback);
    await store._migrateFromJson();
    return store;
  }

  /// Imports the legacy JSON cache when the table is empty. Best-effort:
  /// a failure here never blocks startup.
  Future<void> _migrateFromJson() async {
    try {
      final existing = await _db.query(_table, limit: 1);
      if (existing.isNotEmpty) return;
      final json = _jsonFallback ?? JsonLocalStore();
      final items = await json.loadItems();
      if (items.isEmpty) return;
      await saveItems(items);
    } catch (_) {
      // Migration is best-effort; the SQLite store still works empty.
    }
  }

  @override
  Future<List<ClipItem>> loadItems() async {
    final rows = await _db.query(
      _table,
      orderBy: 'updated_at DESC',
    );
    return rows
        .map((r) => ClipItem.fromRow(
              Map<String, dynamic>.from(
                  jsonDecode(r['data'] as String) as Map),
            ))
        .toList();
  }

  @override
  Future<void> saveItems(List<ClipItem> items) async {
    await _db.transaction((txn) async {
      await txn.delete(_table);
      for (final item in items) {
        await txn.insert(_table, _row(item));
      }
    });
  }

  @override
  Future<void> upsert(ClipItem item) async {
    await _db.insert(
      _table,
      _row(item),
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  @override
  Future<void> delete(String id) async {
    await _db.delete(_table, where: 'id = ?', whereArgs: [id]);
  }

  Map<String, Object?> _row(ClipItem item) {
    final row = item.toRow();
    // toRow() omits tag/collection lists; keep them in the local payload so
    // a reload does not lose them.
    row['tags'] = item.tagIds;
    row['collections'] = item.collectionIds;
    return {
      'id': item.id,
      'data': jsonEncode(row),
      'updated_at': item.updatedAt.millisecondsSinceEpoch,
      'deleted_at': item.deletedAt?.millisecondsSinceEpoch,
    };
  }
}
