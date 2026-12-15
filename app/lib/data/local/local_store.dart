import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:sqflite_common_ffi/sqflite_common_ffi.dart';

import '../models/clip_item.dart';
import '../models/item_revision.dart';
import 'sqlite_local_store.dart';

/// Local cache abstraction. The repository only depends on this interface;
/// the concrete implementation is chosen at startup (SQLite preferred,
/// JSON file fallback when SQLite cannot open).
abstract class LocalStore {
  Future<List<ClipItem>> loadItems();
  Future<void> saveItems(List<ClipItem> items);
  Future<void> upsert(ClipItem item);
  Future<void> delete(String id);

  /// Stores a pre-edit snapshot of an item for version history.
  Future<void> saveRevision(ItemRevision revision);

  /// Returns revisions for an item, newest first.
  Future<List<ItemRevision>> loadRevisions(String itemId);

  /// Removes all revisions of an item (called on hard delete).
  Future<void> deleteRevisions(String itemId);

  /// Full-text search over the local cache. Returns matched item ids in
  /// rank order; empty when FTS is unavailable (caller falls back to scan).
  Future<List<String>> searchFts(String query, {int limit = 50}) async => const [];
}

/// JSON-file-backed cache. Used as the fallback when SQLite cannot open,
/// and as the migration source for first launch.
class JsonLocalStore implements LocalStore {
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
  Future<List<String>> searchFts(String query, {int limit = 50}) async => const [];
}

/// Lazily resolves the real store on first use: SQLite on supported
/// platforms, JSON file fallback on any failure.
class LazyLocalStore implements LocalStore {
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
  Future<void> saveItems(List<ClipItem> items) async =>
      (await _resolve()).saveItems(items);

  @override
  Future<void> upsert(ClipItem item) async => (await _resolve()).upsert(item);

  @override
  Future<void> delete(String id) async => (await _resolve()).delete(id);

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
}
