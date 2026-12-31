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

/// SQLite-backed local cache.
///
/// The `items` row stores card metadata in dedicated columns (title, excerpt,
/// site, tags, collections, timestamps) while the full body lives in a
/// separate `items_bodies` row keyed by item id. List projections never touch
/// the body column; detail screens read the body by id. FTS5 keeps indexing
/// title, excerpt, body, tags and category, but list queries join only the
/// metadata table. The legacy JSON file cache is imported once on first open
/// and then left untouched as a backup.
class SqliteLocalStore implements LocalStore {
  SqliteLocalStore._(this._db, this._jsonFallback);

  final Database _db;
  final JsonLocalStore? _jsonFallback;

  static const _table = 'items';
  static const _bodyTable = 'items_bodies';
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
            'pickclip.db',
          );
    final db = await f.openDatabase(
      path,
      options: OpenDatabaseOptions(
        version: 8,
        onCreate: (db, version) async {
          await _createItemsTable(db);
          await _createRevisionsTable(db);
          await _createFtsTable(db);
          await _createHighlightsTable(db);
          await _createAttachmentsTable(db);
          await _createSyncBaseTable(db);
          await _createSyncMetaTable(db);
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
          if (oldVersion < 7) {
            await _splitBodyColumns(db);
          }
          if (oldVersion < 8) {
            await _createSyncMetaTable(db);
          }
        },
      ),
    );
    final store = SqliteLocalStore._(db, jsonFallback);
    await store._migrateFromJson();
    return store;
  }

  static Future<void> _createItemsTable(Database db) async {
    await db.execute('''
      CREATE TABLE $_table (
        id TEXT PRIMARY KEY,
        title TEXT NOT NULL DEFAULT '',
        excerpt TEXT,
        site_name TEXT,
        site_favicon TEXT,
        author TEXT,
        canonical_url TEXT NOT NULL DEFAULT '',
        url TEXT NOT NULL DEFAULT '',
        content_hash TEXT,
        category_path TEXT,
        language TEXT,
        tag_ids TEXT NOT NULL DEFAULT '[]',
        collection_ids TEXT NOT NULL DEFAULT '[]',
        user_id TEXT NOT NULL DEFAULT '',
        metadata TEXT NOT NULL DEFAULT '{}',
        revision INTEGER NOT NULL DEFAULT 1,
        device_source TEXT,
        word_count INTEGER,
        reading_minutes INTEGER,
        published_at TEXT,
        clipped_at TEXT,
        created_at TEXT,
        updated_at INTEGER NOT NULL,
        deleted_at INTEGER
      )
    ''');
    await db.execute(
        'CREATE INDEX idx_items_updated ON $_table(updated_at DESC)');
    await db.execute('''
      CREATE TABLE $_bodyTable (
        item_id TEXT PRIMARY KEY,
        content TEXT,
        FOREIGN KEY (item_id) REFERENCES $_table(id) ON DELETE CASCADE
      )
    ''');
  }

  /// Migration from the v6 single-JSON `data` column: expand metadata into
  /// columns and move the body into `items_bodies`, without dropping data.
  static Future<void> _splitBodyColumns(Database db) async {
    await db.execute('ALTER TABLE $_table RENAME TO ${_table}_legacy');
    await _createItemsTable(db);
    final legacyRows = await db.query('${_table}_legacy');
    for (final legacy in legacyRows) {
      final decoded = jsonDecode(legacy['data'] as String) as Map<String, dynamic>;
      final item = ClipItem.fromRow(Map<String, dynamic>.from(decoded));
      await db.insert(_table, _metadataRow(item));
      await db.insert(_bodyTable, _bodyRow(item),
          conflictAlgorithm: ConflictAlgorithm.replace);
    }
    await db.execute('DROP TABLE ${_table}_legacy');
    // Rebuild FTS so tags / category columns match the new metadata layout.
    await db.delete(_ftsTable);
    await _createFtsTable(db);
    await _backfillFts(db);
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
    final rows = await _db.query(_table, orderBy: 'updated_at DESC');
    final result = <ClipItem>[];
    for (final row in rows) {
      final item = await _hydrate(row);
      if (item != null) result.add(item);
    }
    return result;
  }

  @override
  Future<List<ClipItem>> loadItemSummaries() async {
    final rows = await _db.query(_table, orderBy: 'updated_at DESC');
    return rows.map(_itemFromMetadataRow).toList();
  }

  @override
  Future<ClipItem?> getItemById(String id) async {
    final rows = await _db.query(
      _table,
      where: 'id = ?',
      whereArgs: [id],
      limit: 1,
    );
    if (rows.isEmpty) return null;
    final item = await _hydrate(rows.first);
    return (item != null && !item.isDeleted) ? item : null;
  }

  @override
  Future<List<ClipItem>> loadItemsChangedSince(int sinceMs) async {
    // Inclusive boundary: rows sharing the cursor millisecond are replayed.
    // Upsert keys on id and the conflict merge is idempotent, so a repeated
    // boundary row overwrites the existing copy instead of duplicating it;
    // a strict `>` cursor could otherwise miss rows stamped the same ms.
    final rows = await _db.query(
      _table,
      where: 'updated_at >= ?',
      whereArgs: [sinceMs],
      orderBy: 'updated_at DESC',
    );
    final result = <ClipItem>[];
    for (final row in rows) {
      final item = await _hydrate(row);
      if (item != null) result.add(item);
    }
    return result;
  }

  @override
  Future<int> latestUpdatedAtMs() async {
    final row = await _db.rawQuery(
      'SELECT MAX(updated_at) AS max_ms FROM $_table',
    );
    final value = row.first['max_ms'];
    return value as int? ?? 0;
  }

  @override
  Future<void> saveItems(List<ClipItem> items) async {
    // Reserved for the legacy JSON cache migration. Daily writes go through
    // [upsert]; bulk replacement must rebuild FTS in the same transaction.
    await _db.transaction((txn) async {
      await txn.delete(_table);
      await txn.delete(_bodyTable);
      await txn.delete(_ftsTable);
      for (final item in items) {
        await txn.insert(_table, _metadataRow(item));
        await txn.insert(_bodyTable, _bodyRow(item));
        await txn.insert(_ftsTable, _ftsRow(item));
      }
    });
  }

  @override
  Future<void> upsert(ClipItem item) async {
    await _db.transaction((txn) async {
      await txn.insert(
        _table,
        _metadataRow(item),
        conflictAlgorithm: ConflictAlgorithm.replace,
      );
      await txn.insert(
        _bodyTable,
        _bodyRow(item),
        conflictAlgorithm: ConflictAlgorithm.replace,
      );
      await txn.delete(_ftsTable, where: 'item_id = ?', whereArgs: [item.id]);
      await txn.insert(_ftsTable, _ftsRow(item));
    });
  }

  @override
  Future<void> delete(String id) async {
    await _db.delete(_table, where: 'id = ?', whereArgs: [id]);
    await _db.delete(_bodyTable, where: 'item_id = ?', whereArgs: [id]);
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

  static Future<void> _createSyncMetaTable(Database db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS sync_meta (
        key TEXT PRIMARY KEY,
        value INTEGER NOT NULL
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
  Future<Map<String, ClipItem>> loadSyncBases(Iterable<String> itemIds) async {
    final ids = itemIds.toList();
    if (ids.isEmpty) return const {};
    final placeholders = List.filled(ids.length, '?').join(', ');
    final rows = await _db.rawQuery(
      'SELECT item_id, data FROM sync_base WHERE item_id IN ($placeholders)',
      ids,
    );
    final result = <String, ClipItem>{};
    for (final row in rows) {
      final item = ClipItem.fromRow(
        Map<String, dynamic>.from(jsonDecode(row['data'] as String) as Map),
      );
      result[row['item_id'] as String] = item;
    }
    return result;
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
  Future<void> saveSyncBases(List<ClipItem> items) async {
    if (items.isEmpty) return;
    await _db.transaction((txn) async {
      for (final item in items) {
        final row = item.toRow();
        row['tags'] = item.tagIds;
        row['collections'] = item.collectionIds;
        await txn.insert(
          'sync_base',
          {'item_id': item.id, 'data': jsonEncode(row)},
          conflictAlgorithm: ConflictAlgorithm.replace,
        );
      }
    });
  }

  @override
  Future<void> deleteSyncBase(String itemId) async {
    await _db.delete('sync_base', where: 'item_id = ?', whereArgs: [itemId]);
  }

  @override
  Future<int?> readSyncMeta(String key) async {
    final rows = await _db.query(
      'sync_meta',
      where: 'key = ?',
      whereArgs: [key],
      limit: 1,
    );
    if (rows.isEmpty) return null;
    return rows.first['value'] as int?;
  }

  @override
  Future<void> writeSyncMeta(String key, int value) async {
    await _db.insert(
      'sync_meta',
      {'key': key, 'value': value},
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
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
        final body = await db.query(
          _bodyTable,
          where: 'item_id = ?',
          whereArgs: [r['id']],
          limit: 1,
        );
        final metadata = _itemFromMetadataRow(r);
        final content = body.isEmpty ? null : body.first['content'] as String?;
        final item = metadata.copyWith(content: content);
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

  /// Metadata columns persisted on the main `items` row.
  static Map<String, Object?> _metadataRow(ClipItem item) {
    return {
      'id': item.id,
      'title': item.title,
      'excerpt': item.excerpt,
      'site_name': item.siteName,
      'site_favicon': item.siteFavicon,
      'author': item.author,
      'canonical_url': item.canonicalUrl,
      'url': item.url,
      'content_hash': item.contentHash,
      'category_path': item.categoryPath,
      'language': item.language,
      'tag_ids': jsonEncode(item.tagIds),
      'collection_ids': jsonEncode(item.collectionIds),
      'user_id': item.userId,
      'metadata': jsonEncode(item.metadata),
      'revision': item.revision,
      'device_source': item.deviceSource,
      'word_count': item.wordCount,
      'reading_minutes': item.readingMinutes,
      'published_at': item.publishedAt?.toIso8601String(),
      'clipped_at': item.clippedAt.toIso8601String(),
      'created_at': item.createdAt.toIso8601String(),
      'updated_at': item.updatedAt.millisecondsSinceEpoch,
      'deleted_at': item.deletedAt?.millisecondsSinceEpoch,
    };
  }

  /// Body row: only the long-form content; everything else stays in metadata.
  static Map<String, Object?> _bodyRow(ClipItem item) {
    return {
      'item_id': item.id,
      'content': item.content,
    };
  }

  static List<String> _stringList(Object? value) =>
      (value as List?)?.map((e) => e.toString()).toList() ?? const [];

  /// Rebuilds the lightweight card projection from a metadata row; body is
  /// left null until [_hydrate] joins the body table.
  static ClipItem _itemFromMetadataRow(Map<String, Object?> row) {
    final tagIds = _stringList(jsonDecode(row['tag_ids'] as String? ?? '[]'));
    final collectionIds =
        _stringList(jsonDecode(row['collection_ids'] as String? ?? '[]'));
    final metadata = (jsonDecode(row['metadata'] as String? ?? '{}') as Map?)
        ?.cast<String, dynamic>() ??
        <String, dynamic>{};
    return ClipItem(
      id: row['id'] as String,
      userId: row['user_id'] as String? ?? 'local-user',
      canonicalUrl: row['canonical_url'] as String? ?? '',
      url: row['url'] as String? ?? '',
      contentHash: row['content_hash'] as String?,
      title: row['title'] as String? ?? '',
      siteName: row['site_name'] as String?,
      siteFavicon: row['site_favicon'] as String?,
      author: row['author'] as String?,
      publishedAt: _parseDate(row['published_at']),
      clippedAt: _parseDate(row['clipped_at']) ?? DateTime.now().toUtc(),
      content: null,
      excerpt: row['excerpt'] as String?,
      categoryPath: row['category_path'] as String?,
      language: row['language'] as String?,
      wordCount: row['word_count'] as int?,
      readingMinutes: row['reading_minutes'] as int?,
      metadata: metadata,
      revision: (row['revision'] as num?)?.toInt() ?? 1,
      deviceSource: row['device_source'] as String?,
      deletedAt: row['deleted_at'] == null
          ? null
          : DateTime.fromMillisecondsSinceEpoch(
              row['deleted_at'] as int,
              isUtc: true,
            ),
      createdAt: _parseDate(row['created_at']) ?? DateTime.now().toUtc(),
      updatedAt: DateTime.fromMillisecondsSinceEpoch(
        row['updated_at'] as int? ?? 0,
        isUtc: true,
      ),
      tagIds: tagIds,
      collectionIds: collectionIds,
    );
  }

  static DateTime? _parseDate(Object? value) =>
      value == null ? null : DateTime.tryParse(value.toString());

  /// Joins metadata with the body row and returns the full item; null when the
  /// metadata row is missing its id (defensive).
  Future<ClipItem?> _hydrate(Map<String, Object?> row) async {
    final metadata = _itemFromMetadataRow(row);
    final body = await _db.query(
      _bodyTable,
      where: 'item_id = ?',
      whereArgs: [metadata.id],
      limit: 1,
    );
    final content = body.isEmpty ? null : body.first['content'] as String?;
    return metadata.copyWith(content: content);
  }
}
