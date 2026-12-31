import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:sqflite_common_ffi/sqflite_common_ffi.dart';

import '../models/attachment.dart';
import '../models/clip_item.dart';
import '../models/highlight.dart';
import '../models/item_revision.dart';
import 'sqlite_local_store.dart';

/// Local cache abstraction. The repository only depends on this interface;
/// the concrete implementation is chosen at startup (SQLite preferred,
/// JSON file fallback when SQLite cannot open).
abstract class LocalStore {
  Future<List<ClipItem>> loadItems();

  /// Lightweight list projection: title, excerpt, site, tags, timestamps and
  /// other card metadata, without the full body (`content`). Detail screens
  /// call [getById] to read the body on demand. Stores that cannot split
  /// columns fall back to [loadItems]; the default implementation keeps the
  /// full row so existing in-memory fakes keep working.
  Future<List<ClipItem>> loadItemSummaries() => loadItems();

  /// Reads one item by id without scanning the whole cache; returns null when
  /// missing or soft-deleted. Default fallback loads everything; SQLite and
  /// JSON stores override with an indexed / map lookup.
  Future<ClipItem?> getItemById(String id) async {
    final rows = await loadItems();
    for (final e in rows) {
      if (e.id == id && !e.isDeleted) return e;
    }
    return null;
  }

  Future<void> saveItems(List<ClipItem> items);
  Future<void> upsert(ClipItem item);
  Future<void> delete(String id);

  /// Returns the merge-base snapshots for the given ids in one batch, instead
  /// of one query per item. Missing ids are omitted from the map. Default
  /// implementation reads bases one by one for stores that do not override.
  Future<Map<String, ClipItem>> loadSyncBases(Iterable<String> itemIds) async {
    final result = <String, ClipItem>{};
    for (final id in itemIds) {
      final base = await loadSyncBase(id);
      if (base != null) result[id] = base;
    }
    return result;
  }

  /// Persists several merge-base snapshots in one transactional batch.
  /// Default implementation writes them one by one.
  Future<void> saveSyncBases(List<ClipItem> items) async {
    for (final item in items) {
      await saveSyncBase(item);
    }
  }

  /// Items changed at or after [since] (UTC ms epoch), newest first. The
  /// inclusive boundary replays same-ms rows; upsert-by-id and idempotent
  /// merge keep the replay free of duplicates. Used by incremental sync;
  /// stores without a cursor table return the full list.
  Future<List<ClipItem>> loadItemsChangedSince(int sinceMs) => loadItems();

  /// Highest `updated_at` (UTC ms epoch) currently cached, or 0 when empty.
  Future<int> latestUpdatedAtMs() async {
    final rows = await loadItems();
    var latest = 0;
    for (final e in rows) {
      final ms = e.updatedAt.millisecondsSinceEpoch;
      if (ms > latest) latest = ms;
    }
    return latest;
  }

  /// Stores a pre-edit snapshot of an item for version history.
  Future<void> saveRevision(ItemRevision revision);

  /// Returns revisions for an item, newest first.
  Future<List<ItemRevision>> loadRevisions(String itemId);

  /// Removes all revisions of an item (called on hard delete).
  Future<void> deleteRevisions(String itemId);

  /// Full-text search over the local cache. Returns matched item ids in
  /// rank order; empty when FTS is unavailable (caller falls back to scan).
  Future<List<String>> searchFts(String query, {int limit = 50}) async => const [];

  /// Upserts a highlight (local-first). Default no-op for stores that do not
  /// persist highlights; concrete stores override.
  Future<void> saveHighlight(Highlight highlight) async {}

  /// Returns active highlights for an item, newest first.
  Future<List<Highlight>> loadHighlights(String itemId) async => const [];

  /// Returns all active highlights across items (used by sync reconciliation).
  Future<List<Highlight>> loadAllHighlights() async => const [];

  /// Hard-deletes a highlight locally.
  Future<void> deleteHighlight(String id) async {}

  /// Upserts an attachment metadata row (local-first). Default no-op for
  /// stores that do not persist attachments; concrete stores override.
  Future<void> saveAttachment(Attachment attachment) async {}

  /// Returns active attachments for an item, newest first.
  Future<List<Attachment>> loadAttachments(String itemId) async => const [];

  /// Returns all active attachments across items (used by sync reconciliation).
  Future<List<Attachment>> loadAllAttachments() async => const [];

  /// Hard-deletes an attachment locally.
  Future<void> deleteAttachment(String id) async {}

  /// Last known synced version of an item, used as the 3-way merge base.
  /// Returns null when no base has been recorded yet.
  Future<ClipItem?> loadSyncBase(String itemId) async => null;

  /// Records the settled synced version of an item as the merge base.
  Future<void> saveSyncBase(ClipItem item) async {}

  /// Removes the base snapshot for an item (called on hard delete).
  Future<void> deleteSyncBase(String itemId) async {}

  /// Reads a small persistent sync cursor/metadata value. Stores without a
  /// key-value table return null; callers treat that as a full feed.
  Future<int?> readSyncMeta(String key) async => null;

  /// Persists a small sync cursor/metadata value. Default is a no-op for
  /// in-memory and legacy JSON stores.
  Future<void> writeSyncMeta(String key, int value) async {}
}

/// JSON-file-backed cache. Used as the fallback when SQLite cannot open,
/// and as the migration source for first launch.
class JsonLocalStore implements LocalStore {
  // ignore: prefer_initializing_formals
  JsonLocalStore({Directory? directory}) : _directory = directory;

  final Directory? _directory;
  File? _itemsFile;

  Future<File> _resolveFile() async {
    if (_itemsFile != null) return _itemsFile!;
    final dir = _directory ?? await getApplicationDocumentsDirectory();
    _itemsFile = File(p.join(dir.path, 'cache', 'items.json'));
    if (!await _itemsFile!.parent.exists()) {
      await _itemsFile!.parent.create(recursive: true);
    }
    return _itemsFile!;
  }

  Future<File> _resolveRevisionsFile() async {
    final dir = _directory ?? await getApplicationDocumentsDirectory();
    final file = File(p.join(dir.path, 'cache', 'revisions.json'));
    if (!await file.parent.exists()) {
      await file.parent.create(recursive: true);
    }
    return file;
  }

  Future<File> _resolveHighlightsFile() async {
    final dir = _directory ?? await getApplicationDocumentsDirectory();
    final file = File(p.join(dir.path, 'cache', 'highlights.json'));
    if (!await file.parent.exists()) {
      await file.parent.create(recursive: true);
    }
    return file;
  }

  Future<File> _resolveAttachmentsFile() async {
    final dir = _directory ?? await getApplicationDocumentsDirectory();
    final file = File(p.join(dir.path, 'cache', 'attachments.json'));
    if (!await file.parent.exists()) {
      await file.parent.create(recursive: true);
    }
    return file;
  }

  Future<File> _resolveSyncBaseFile() async {
    final dir = _directory ?? await getApplicationDocumentsDirectory();
    final file = File(p.join(dir.path, 'cache', 'sync_base.json'));
    if (!await file.parent.exists()) {
      await file.parent.create(recursive: true);
    }
    return file;
  }

  Future<Map<String, ClipItem>> _loadAllSyncBase() async {
    final file = await _resolveSyncBaseFile();
    if (!await file.exists()) return {};
    final raw = await file.readAsString();
    if (raw.trim().isEmpty) return {};
    final map = jsonDecode(raw) as Map<String, dynamic>;
    return map.map((k, v) => MapEntry(
        k, ClipItem.fromRow(Map<String, dynamic>.from(v as Map))));
  }

  Future<void> _saveAllSyncBase(Map<String, ClipItem> bases) async {
    final file = await _resolveSyncBaseFile();
    final payload = bases.map((k, e) {
      final row = e.toRow();
      row['tags'] = e.tagIds;
      row['collections'] = e.collectionIds;
      return MapEntry(k, row);
    });
    await file.writeAsString(jsonEncode(payload));
  }

  Future<List<Attachment>> _loadAllAttachments() async {
    final file = await _resolveAttachmentsFile();
    if (!await file.exists()) return [];
    final raw = await file.readAsString();
    if (raw.trim().isEmpty) return [];
    final list = jsonDecode(raw) as List;
    return list
        .map((e) => Attachment.fromRow(e as Map<String, dynamic>))
        .toList();
  }

  Future<void> _saveAllAttachments(List<Attachment> attachments) async {
    final file = await _resolveAttachmentsFile();
    await file.writeAsString(
      jsonEncode(attachments.map((e) => e.toRow()).toList()),
    );
  }

  Future<List<Highlight>> _loadAllHighlights() async {
    final file = await _resolveHighlightsFile();
    if (!await file.exists()) return [];
    final raw = await file.readAsString();
    if (raw.trim().isEmpty) return [];
    final list = jsonDecode(raw) as List;
    return list
        .map((e) => Highlight.fromRow(e as Map<String, dynamic>))
        .toList();
  }

  Future<void> _saveAllHighlights(List<Highlight> highlights) async {
    final file = await _resolveHighlightsFile();
    await file.writeAsString(
      jsonEncode(highlights.map((e) => e.toRow()).toList()),
    );
  }

  Future<List<ItemRevision>> _loadAllRevisions() async {
    final file = await _resolveRevisionsFile();
    if (!await file.exists()) return [];
    final raw = await file.readAsString();
    if (raw.trim().isEmpty) return [];
    final list = jsonDecode(raw) as List;
    return list
        .map((e) => ItemRevision.fromRow(e as Map<String, dynamic>))
        .toList();
  }

  Future<void> _saveAllRevisions(List<ItemRevision> revisions) async {
    final file = await _resolveRevisionsFile();
    await file.writeAsString(
      jsonEncode(revisions.map((e) => e.toRow()).toList()),
    );
  }

  @override
  Future<List<ClipItem>> loadItems() async {
    final file = await _resolveFile();
    if (!await file.exists()) return [];
    final raw = await file.readAsString();
    if (raw.trim().isEmpty) return [];
    final list = jsonDecode(raw) as List;
    return list
        .map((e) => ClipItem.fromRow(e as Map<String, dynamic>))
        .toList();
  }

  @override
  Future<void> saveItems(List<ClipItem> items) async {
    final file = await _resolveFile();
    // toRow() omits tag/collection lists; keep them in the JSON payload so a
    // reload does not lose them.
    final payload = items.map((e) {
      final row = e.toRow();
      row['tags'] = e.tagIds;
      row['collections'] = e.collectionIds;
      return row;
    }).toList();
    await file.writeAsString(jsonEncode(payload));
  }

  @override
  Future<void> upsert(ClipItem item) async {
    final items = await loadItems();
    final index = items.indexWhere((e) => e.id == item.id);
    if (index >= 0) {
      items[index] = item;
    } else {
      items.add(item);
    }
    await saveItems(items);
  }

  @override
  Future<void> delete(String id) async {
    final items = await loadItems()..removeWhere((e) => e.id == id);
    await saveItems(items);
    await deleteRevisions(id);
    final highlights = await _loadAllHighlights();
    final kept = highlights.where((h) => h.itemId != id).toList();
    if (kept.length != highlights.length) await _saveAllHighlights(kept);
    final attachments = await _loadAllAttachments();
    final keptAttachments =
        attachments.where((a) => a.itemId != id).toList();
    if (keptAttachments.length != attachments.length) {
      await _saveAllAttachments(keptAttachments);
    }
    await deleteSyncBase(id);
  }

  @override
  Future<void> saveRevision(ItemRevision revision) async {
    final revisions = await _loadAllRevisions();
    final index = revisions.indexWhere((e) => e.id == revision.id);
    if (index >= 0) {
      revisions[index] = revision;
    } else {
      revisions.add(revision);
    }
    await _saveAllRevisions(revisions);
  }

  @override
  Future<List<ItemRevision>> loadRevisions(String itemId) async {
    final revisions = await _loadAllRevisions();
    final matched = revisions.where((e) => e.itemId == itemId).toList()
      ..sort((a, b) => b.revision.compareTo(a.revision));
    return matched;
  }

  @override
  Future<void> deleteRevisions(String itemId) async {
    final revisions = await _loadAllRevisions();
    final kept = revisions.where((e) => e.itemId != itemId).toList();
    if (kept.length != revisions.length) await _saveAllRevisions(kept);
  }

  @override
  Future<void> saveHighlight(Highlight highlight) async {
    final highlights = await _loadAllHighlights();
    final index = highlights.indexWhere((e) => e.id == highlight.id);
    if (index >= 0) {
      highlights[index] = highlight;
    } else {
      highlights.add(highlight);
    }
    await _saveAllHighlights(highlights);
  }

  @override
  Future<List<Highlight>> loadHighlights(String itemId) async {
    final highlights = await _loadAllHighlights();
    final matched = highlights
        .where((h) => h.itemId == itemId && h.deletedAt == null)
        .toList()
      ..sort((a, b) => (b.createdAt ?? DateTime.now())
          .compareTo(a.createdAt ?? DateTime.now()));
    return matched;
  }

  @override
  Future<List<Highlight>> loadAllHighlights() async {
    return (await _loadAllHighlights()).where((h) => h.deletedAt == null).toList();
  }

  @override
  Future<void> deleteHighlight(String id) async {
    final highlights = await _loadAllHighlights();
    final kept = highlights.where((h) => h.id != id).toList();
    if (kept.length != highlights.length) await _saveAllHighlights(kept);
  }

  @override
  Future<void> saveAttachment(Attachment attachment) async {
    final attachments = await _loadAllAttachments();
    final index = attachments.indexWhere((e) => e.id == attachment.id);
    if (index >= 0) {
      attachments[index] = attachment;
    } else {
      attachments.add(attachment);
    }
    await _saveAllAttachments(attachments);
  }

  @override
  Future<List<Attachment>> loadAttachments(String itemId) async {
    final attachments = await _loadAllAttachments();
    final matched = attachments
        .where((a) => a.itemId == itemId && a.deletedAt == null)
        .toList()
      ..sort((a, b) => (b.createdAt ?? DateTime.now())
          .compareTo(a.createdAt ?? DateTime.now()));
    return matched;
  }

  @override
  Future<List<Attachment>> loadAllAttachments() async {
    return (await _loadAllAttachments())
        .where((a) => a.deletedAt == null)
        .toList();
  }

  @override
  Future<void> deleteAttachment(String id) async {
    final attachments = await _loadAllAttachments();
    final kept = attachments.where((a) => a.id != id).toList();
    if (kept.length != attachments.length) await _saveAllAttachments(kept);
  }

  @override
  Future<ClipItem?> loadSyncBase(String itemId) async {
    final bases = await _loadAllSyncBase();
    return bases[itemId];
  }

  @override
  Future<void> saveSyncBase(ClipItem item) async {
    final bases = await _loadAllSyncBase();
    bases[item.id] = item;
    await _saveAllSyncBase(bases);
  }

  @override
  Future<void> deleteSyncBase(String itemId) async {
    final bases = await _loadAllSyncBase();
    if (bases.remove(itemId) != null) await _saveAllSyncBase(bases);
  }

  // The JSON fallback is used only when SQLite cannot open. Keeping deletion
  // cursors in memory means a fallback launch reconciles the full tombstone
  // feed, which remains safe and idempotent.
  @override
  Future<int?> readSyncMeta(String key) async => null;

  @override
  Future<void> writeSyncMeta(String key, int value) async {}

  @override
  Future<List<String>> searchFts(String query, {int limit = 50}) async => const [];

  @override
  Future<ClipItem?> getItemById(String id) async {
    final rows = await loadItems();
    for (final e in rows) {
      if (e.id == id && !e.isDeleted) return e;
    }
    return null;
  }

  @override
  Future<List<ClipItem>> loadItemSummaries() => loadItems();

  @override
  Future<Map<String, ClipItem>> loadSyncBases(Iterable<String> itemIds) async {
    final result = <String, ClipItem>{};
    for (final id in itemIds) {
      final base = await loadSyncBase(id);
      if (base != null) result[id] = base;
    }
    return result;
  }

  @override
  Future<void> saveSyncBases(List<ClipItem> items) async {
    for (final item in items) {
      await saveSyncBase(item);
    }
  }

  @override
  Future<int> latestUpdatedAtMs() async {
    var latest = 0;
    for (final e in await loadItems()) {
      final ms = e.updatedAt.millisecondsSinceEpoch;
      if (ms > latest) latest = ms;
    }
    return latest;
  }

  @override
  Future<List<ClipItem>> loadItemsChangedSince(int sinceMs) async {
    return (await loadItems())
        .where((e) => e.updatedAt.millisecondsSinceEpoch >= sinceMs)
        .toList();
  }
}

/// Lazily resolves the real store on first use: SQLite on supported
/// platforms, JSON file fallback on any failure.
class LazyLocalStore implements LocalStore {
  // ignore: prefer_initializing_formals
  LazyLocalStore({LocalStore? fallback}) : _fallback = fallback;

  final LocalStore? _fallback;
  Future<LocalStore>? _resolved;

  Future<LocalStore> _resolve() {
    return _resolved ??= _create();
  }

  Future<LocalStore> _create() async {
    try {
      DatabaseFactory? factory;
      if (Platform.isWindows || Platform.isLinux || Platform.isMacOS) {
        // sqflite's native implementation only covers iOS/Android; desktop
        // uses the ffi implementation bundled with sqlite3.
        sqfliteFfiInit();
        factory = databaseFactoryFfi;
      }
      return await SqliteLocalStore.open(factory: factory);
    } catch (_) {
      return _fallback ?? JsonLocalStore();
    }
  }

  @override
  Future<List<ClipItem>> loadItems() async => (await _resolve()).loadItems();

  @override
  Future<List<ClipItem>> loadItemSummaries() =>
      _resolve().then((store) => store.loadItemSummaries());

  @override
  Future<ClipItem?> getItemById(String id) =>
      _resolve().then((store) => store.getItemById(id));

  @override
  Future<void> saveItems(List<ClipItem> items) async =>
      (await _resolve()).saveItems(items);

  @override
  Future<void> upsert(ClipItem item) async => (await _resolve()).upsert(item);

  @override
  Future<void> delete(String id) async => (await _resolve()).delete(id);

  @override
  Future<Map<String, ClipItem>> loadSyncBases(Iterable<String> itemIds) =>
      _resolve().then((store) => store.loadSyncBases(itemIds));

  @override
  Future<void> saveSyncBases(List<ClipItem> items) =>
      _resolve().then((store) => store.saveSyncBases(items));

  @override
  Future<List<ClipItem>> loadItemsChangedSince(int sinceMs) =>
      _resolve().then((store) => store.loadItemsChangedSince(sinceMs));

  @override
  Future<int> latestUpdatedAtMs() =>
      _resolve().then((store) => store.latestUpdatedAtMs());

  @override
  Future<void> saveRevision(ItemRevision revision) async =>
      (await _resolve()).saveRevision(revision);

  @override
  Future<List<ItemRevision>> loadRevisions(String itemId) async =>
      (await _resolve()).loadRevisions(itemId);

  @override
  Future<void> deleteRevisions(String itemId) async =>
      (await _resolve()).deleteRevisions(itemId);

  @override
  Future<List<String>> searchFts(String query, {int limit = 50}) async =>
      (await _resolve()).searchFts(query, limit: limit);

  @override
  Future<void> saveHighlight(Highlight highlight) async =>
      (await _resolve()).saveHighlight(highlight);

  @override
  Future<List<Highlight>> loadHighlights(String itemId) async =>
      (await _resolve()).loadHighlights(itemId);

  @override
  Future<List<Highlight>> loadAllHighlights() async =>
      (await _resolve()).loadAllHighlights();

  @override
  Future<void> deleteHighlight(String id) async =>
      (await _resolve()).deleteHighlight(id);

  @override
  Future<void> saveAttachment(Attachment attachment) async =>
      (await _resolve()).saveAttachment(attachment);

  @override
  Future<List<Attachment>> loadAttachments(String itemId) async =>
      (await _resolve()).loadAttachments(itemId);

  @override
  Future<List<Attachment>> loadAllAttachments() async =>
      (await _resolve()).loadAllAttachments();

  @override
  Future<void> deleteAttachment(String id) async =>
      (await _resolve()).deleteAttachment(id);

  @override
  Future<ClipItem?> loadSyncBase(String itemId) async =>
      (await _resolve()).loadSyncBase(itemId);

  @override
  Future<void> saveSyncBase(ClipItem item) async =>
      (await _resolve()).saveSyncBase(item);

  @override
  Future<void> deleteSyncBase(String itemId) async =>
      (await _resolve()).deleteSyncBase(itemId);

  @override
  Future<int?> readSyncMeta(String key) =>
      _resolve().then((store) => store.readSyncMeta(key));

  @override
  Future<void> writeSyncMeta(String key, int value) =>
      _resolve().then((store) => store.writeSyncMeta(key, value));
}