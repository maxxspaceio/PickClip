import 'dart:convert';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:sqflite/sqflite.dart';

import '../models/attachment.dart';
import '../models/clip_item.dart';
import '../models/highlight.dart';
import '../models/item_revision.dart';
import 'fts_tokenizer.dart';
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
  static const _ftsTable = 'items_fts';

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
        version: 6,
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
          await _createRevisionsTable(db);
          await _createFtsTable(db);
          await _createHighlightsTable(db);
          await _createAttachmentsTable(db);
          await _createSyncBaseTable(db);
        },
        onUpgrade: (db, oldVersion, newVersion) async {
          if (oldVersion < 2) {
            await _createRevisionsTable(db);
          }
          if (oldVersion < 3) {
            await _createFtsTable(db);
            await _backfillFts(db);
          }
          if (oldVersion < 4) {
            await _createHighlightsTable(db);
          }
          if (oldVersion < 5) {
            await _createAttachmentsTable(db);
          }
          if (oldVersion < 6) {
            await _createSyncBaseTable(db);
          }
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
      await txn.delete(_ftsTable);
      for (final item in items) {
        await txn.insert(_table, _row(item));
        await txn.insert(_ftsTable, _ftsRow(item));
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
    await _db.delete(_ftsTable, where: 'item_id = ?', whereArgs: [item.id]);
    await _db.insert(_ftsTable, _ftsRow(item));
  }

  @override
  Future<void> delete(String id) async {
    await _db.delete(_table, where: 'id = ?', whereArgs: [id]);
    await _db.delete(_ftsTable, where: 'item_id = ?', whereArgs: [id]);
    await deleteRevisions(id);
    await _db.delete('highlights', where: 'item_id = ?', whereArgs: [id]);
    await _db.delete('attachments', where: 'item_id = ?', whereArgs: [id]);
    await deleteSyncBase(id);
  }

  static Future<void> _createSyncBaseTable(Database db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS sync_base (
        item_id TEXT PRIMARY KEY,
        data TEXT NOT NULL
      )
    ''');
  }

  @override
  Future<ClipItem?> loadSyncBase(String itemId) async {
    final rows = await _db.query(
      'sync_base',
      where: 'item_id = ?',
      whereArgs: [itemId],
      limit: 1,
    );
    if (rows.isEmpty) return null;
    return ClipItem.fromRow(
      Map<String, dynamic>.from(jsonDecode(rows.first['data'] as String) as Map),
    );
  }

  @override
  Future<void> saveSyncBase(ClipItem item) async {
    final row = item.toRow();
    row['tags'] = item.tagIds;
    row['collections'] = item.collectionIds;
    await _db.insert(
      'sync_base',
      {'item_id': item.id, 'data': jsonEncode(row)},
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  @override
  Future<void> deleteSyncBase(String itemId) async {
    await _db.delete('sync_base', where: 'item_id = ?', whereArgs: [itemId]);
  }

  static Future<void> _createAttachmentsTable(Database db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS attachments (
        id TEXT PRIMARY KEY,
        item_id TEXT NOT NULL,
        kind TEXT NOT NULL,
        storage_path TEXT NOT NULL,
        file_name TEXT,
        mime_type TEXT,
        size_bytes INTEGER,
        created_at INTEGER NOT NULL,
        deleted_at INTEGER
      )
    ''');
    await db.execute(
        'CREATE INDEX IF NOT EXISTS idx_attachments_item ON attachments(item_id, created_at DESC)');
  }

  @override
  Future<void> saveAttachment(Attachment attachment) async {
    await _db.insert(
      'attachments',
      {
        'id': attachment.id,
        'item_id': attachment.itemId,
        'kind': attachment.kind,
        'storage_path': attachment.storagePath,
        'file_name': attachment.fileName,
        'mime_type': attachment.mimeType,
        'size_bytes': attachment.sizeBytes,
        'created_at': (attachment.createdAt ?? DateTime.now().toUtc())
            .millisecondsSinceEpoch,
        'deleted_at': attachment.deletedAt?.millisecondsSinceEpoch,
      },
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  @override
  Future<List<Attachment>> loadAttachments(String itemId) async {
    final rows = await _db.query(
      'attachments',
      where: 'item_id = ? AND deleted_at IS NULL',
      whereArgs: [itemId],
      orderBy: 'created_at DESC, rowid DESC',
    );
    return rows.map(_attachmentFromRow).toList();
  }

  @override
  Future<List<Attachment>> loadAllAttachments() async {
    final rows = await _db.query(
      'attachments',
      where: 'deleted_at IS NULL',
      orderBy: 'created_at DESC, rowid DESC',
    );
    return rows.map(_attachmentFromRow).toList();
  }

  @override
  Future<void> deleteAttachment(String id) async {
    await _db.delete('attachments', where: 'id = ?', whereArgs: [id]);
  }

  Attachment _attachmentFromRow(Map<String, Object?> r) {
    return Attachment(
      id: r['id'] as String,
      userId: 'local-user',
      itemId: r['item_id'] as String,
      kind: r['kind'] as String,
      storagePath: r['storage_path'] as String,
      fileName: r['file_name'] as String?,
      mimeType: r['mime_type'] as String?,
      sizeBytes: r['size_bytes'] as int?,
      createdAt: DateTime.fromMillisecondsSinceEpoch(
        r['created_at'] as int,
        isUtc: true,
      ),
      deletedAt: r['deleted_at'] == null
          ? null
          : DateTime.fromMillisecondsSinceEpoch(
              r['deleted_at'] as int,
              isUtc: true,
            ),
    );
  }

  static Future<void> _createHighlightsTable(Database db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS highlights (
        id TEXT PRIMARY KEY,
        item_id TEXT NOT NULL,
        quote TEXT NOT NULL,
        context TEXT,
        position TEXT,
        color TEXT,
        created_at INTEGER NOT NULL,
        updated_at INTEGER NOT NULL,
        deleted_at INTEGER
      )
    ''');
    await db.execute(
        'CREATE INDEX IF NOT EXISTS idx_highlights_item ON highlights(item_id, created_at DESC)');
  }

  @override
  Future<void> saveHighlight(Highlight highlight) async {
    await _db.insert(
      'highlights',
      {
        'id': highlight.id,
        'item_id': highlight.itemId,
        'quote': highlight.quote,
        'context': highlight.context,
        'position': highlight.position == null
            ? null
            : jsonEncode(highlight.position),
        'color': highlight.color,
        'created_at': (highlight.createdAt ?? DateTime.now().toUtc())
            .millisecondsSinceEpoch,
        'updated_at': (highlight.updatedAt ?? DateTime.now().toUtc())
            .millisecondsSinceEpoch,
        'deleted_at': highlight.deletedAt?.millisecondsSinceEpoch,
      },
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  @override
  Future<List<Highlight>> loadHighlights(String itemId) async {
    final rows = await _db.query(
      'highlights',
      where: 'item_id = ? AND deleted_at IS NULL',
      whereArgs: [itemId],
      orderBy: 'created_at DESC, rowid DESC',
    );
    return rows.map(_highlightFromRow).toList();
  }

  @override
  Future<List<Highlight>> loadAllHighlights() async {
    final rows = await _db.query(
      'highlights',
      where: 'deleted_at IS NULL',
      orderBy: 'created_at DESC, rowid DESC',
    );
    return rows.map(_highlightFromRow).toList();
  }

  @override
  Future<void> deleteHighlight(String id) async {
    await _db.delete('highlights', where: 'id = ?', whereArgs: [id]);
  }

  Highlight _highlightFromRow(Map<String, Object?> r) {
    return Highlight(
      id: r['id'] as String,
      userId: 'local-user',
      itemId: r['item_id'] as String,
      quote: r['quote'] as String,
      context: r['context'] as String?,
      position: r['position'] == null
          ? null
          : (jsonDecode(r['position'] as String) as Map?)
              ?.cast<String, dynamic>(),
      color: r['color'] as String?,
      createdAt: DateTime.fromMillisecondsSinceEpoch(
        r['created_at'] as int,
        isUtc: true,
      ),
      updatedAt: DateTime.fromMillisecondsSinceEpoch(
        r['updated_at'] as int,
        isUtc: true,
      ),
      deletedAt: r['deleted_at'] == null
          ? null
          : DateTime.fromMillisecondsSinceEpoch(
              r['deleted_at'] as int,
              isUtc: true,
            ),
    );
  }

  static Future<void> _createRevisionsTable(Database db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS item_revisions (
        id TEXT PRIMARY KEY,
        item_id TEXT NOT NULL,
        revision INTEGER NOT NULL,
        snapshot TEXT NOT NULL,
        changed_by TEXT,
        created_at INTEGER NOT NULL
      )
    ''');
    await db.execute(
        'CREATE INDEX IF NOT EXISTS idx_revisions_item ON item_revisions(item_id, revision DESC)');
  }

  static Future<void> _createFtsTable(Database db) async {
    await db.execute('''
      CREATE VIRTUAL TABLE IF NOT EXISTS $_ftsTable USING fts5(
        item_id UNINDEXED,
        title,
        excerpt,
        content,
        tags,
        category
      )
    ''');
  }

  /// Rebuilds the FTS index from existing rows after an upgrade. Best-effort:
  /// a failure here never blocks startup; the index simply stays empty until
  /// the next upsert.
  static Future<void> _backfillFts(Database db) async {
    try {
      final rows = await db.query(_table);
      for (final r in rows) {
        final item = ClipItem.fromRow(
          Map<String, dynamic>.from(jsonDecode(r['data'] as String) as Map),
        );
        await db.insert(_ftsTable, _ftsRow(item));
      }
    } catch (_) {
      // Best-effort backfill; FTS degrades to in-memory scan.
    }
  }

  /// FTS row for an item. Text is pre-tokenized for CJK substring recall.
  static Map<String, Object?> _ftsRow(ClipItem item) {
    String tokenize(String? text) =>
        FtsTokenizer.indexTokens(text ?? '').join(' ');
    return {
      'item_id': item.id,
      'title': tokenize(item.title),
      'excerpt': tokenize(item.excerpt),
      'content': tokenize(item.content),
      'tags': tokenize(item.tagIds.join(' ')),
      'category': tokenize(item.categoryPath),
    };
  }

  @override
  Future<List<String>> searchFts(String query, {int limit = 50}) async {
    final expr = FtsTokenizer.matchExpression(query);
    if (expr == null) return const [];
    try {
      final rows = await _db.rawQuery(
        '''
        SELECT f.item_id
        FROM $_ftsTable f
        JOIN $_table i ON i.id = f.item_id
        WHERE $_ftsTable MATCH ? AND i.deleted_at IS NULL
        ORDER BY f.rank
        LIMIT ?
        ''',
        [expr, limit],
      );
      return rows.map((r) => r['item_id'] as String).toList();
    } catch (_) {
      // FTS unavailable or query syntax rejected; caller falls back to scan.
      return const [];
    }
  }

  @override
  Future<void> saveRevision(ItemRevision revision) async {
    await _db.insert(
      'item_revisions',
      {
        'id': revision.id,
        'item_id': revision.itemId,
        'revision': revision.revision,
        'snapshot': jsonEncode(revision.snapshot),
        'changed_by': revision.changedBy,
        'created_at': revision.createdAt.millisecondsSinceEpoch,
      },
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  @override
  Future<List<ItemRevision>> loadRevisions(String itemId) async {
    final rows = await _db.query(
      'item_revisions',
      where: 'item_id = ?',
      whereArgs: [itemId],
      orderBy: 'revision DESC',
    );
    return rows
        .map((r) => ItemRevision.fromRow({
              'id': r['id'],
              'item_id': r['item_id'],
              'revision': r['revision'],
              'snapshot': jsonDecode(r['snapshot'] as String),
              'changed_by': r['changed_by'],
              'created_at': DateTime.fromMillisecondsSinceEpoch(
                r['created_at'] as int,
                isUtc: true,
              ).toIso8601String(),
            }))
        .toList();
  }

  @override
  Future<void> deleteRevisions(String itemId) async {
    await _db.delete('item_revisions',
        where: 'item_id = ?', whereArgs: [itemId]);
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
