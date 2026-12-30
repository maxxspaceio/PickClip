import 'package:flutter_test/flutter_test.dart';
import 'package:pickclip/data/local/local_store.dart';
import 'package:pickclip/data/models/clip_item.dart';
import 'package:pickclip/data/models/item_revision.dart';
import 'package:pickclip/data/repositories/item_repository.dart';
import 'package:pickclip/state/clip_store.dart';

/// In-memory local store for unit tests.
class _FakeLocalStore extends LocalStore {
  final Map<String, ClipItem> _rows = {};
  final Map<String, List<ItemRevision>> _revisions = {};

  @override
  Future<List<ClipItem>> loadItems() async => _rows.values.toList();

  @override
  Future<void> saveItems(List<ClipItem> items) async {
    _rows
      ..clear()
      ..addEntries(items.map((e) => MapEntry(e.id, e)));
  }

  @override
  Future<void> upsert(ClipItem item) async => _rows[item.id] = item;

  @override
  Future<void> delete(String id) async {
    _rows.remove(id);
    _revisions.remove(id);
  }

  @override
  Future<void> saveRevision(ItemRevision revision) async {
    _revisions.putIfAbsent(revision.itemId, () => []).add(revision);
  }

  @override
  Future<List<ItemRevision>> loadRevisions(String itemId) async =>
      _revisions[itemId] ?? [];

  @override
  Future<void> deleteRevisions(String itemId) async => _revisions.remove(itemId);

  @override
  Future<List<String>> searchFts(String query, {int limit = 50}) async =>
      const [];
}

ClipItem _item(
  String id, {
  List<String> tags = const [],
  List<String> collections = const [],
  String? siteName,
  String? categoryPath,
}) {
  final now = DateTime.now().toUtc();
  return ClipItem(
    id: id,
    userId: 'user-1',
    canonicalUrl: 'https://example.com/$id',
    url: 'https://example.com/$id',
    title: 'Sample $id',
    tagIds: tags,
    collectionIds: collections,
    siteName: siteName,
    categoryPath: categoryPath,
    clippedAt: now,
    createdAt: now,
    updatedAt: now,
  );
}

void main() {
  test('label and source aggregations memoize within one notification cycle',
      () async {
    final local = _FakeLocalStore();
    final repo = ItemRepository(local: local);
    final store = ClipStore(repository: repo);
    await local.saveItems([
      _item('i1', tags: ['AI'], collections: ['读书'], siteName: 'Example'),
      _item('i2', tags: ['AI', '设计'], collections: ['读书', '工作'],
          siteName: 'Example'),
      _item('i3', tags: ['设计'], siteName: 'Other'),
    ]);
    await store.load();

    expect(store.tagCounts, {'AI': 2, '设计': 2});
    expect(store.collectionCounts, {'读书': 2, '工作': 1});
    expect(store.sourceCounts, {'Example': 2, 'Other': 1});

    // Repeated reads in the same build cycle return the cached instances.
    expect(identical(store.tagCounts, store.tagCounts), isTrue);
    expect(identical(store.collectionCounts, store.collectionCounts), isTrue);
    expect(identical(store.sourceCounts, store.sourceCounts), isTrue);
    expect(identical(store.categoryPaths, store.categoryPaths), isTrue);

    // Aggregations are read-only views.
    expect(() => store.tagCounts['x'] = 1, throwsUnsupportedError);
  });

  test('count caches invalidate after a label mutation and reload', () async {
    final local = _FakeLocalStore();
    final repo = ItemRepository(local: local);
    final store = ClipStore(repository: repo);
    await local.saveItems([
      _item('i1', tags: ['AI'], collections: ['读书']),
    ]);
    await store.load();

    final tagsBefore = store.tagCounts;
    final collectionsBefore = store.collectionCounts;
    expect(tagsBefore, {'AI': 1});
    expect(collectionsBefore, {'读书': 1});

    await store.addTagToItem('i1', '设计');

    expect(store.tagCounts, {'AI': 1, '设计': 1});
    // The mutation reloaded and notified, so the next cycle is a fresh map.
    expect(identical(store.tagCounts, tagsBefore), isFalse);

    await store.removeCollectionFromItem('i1', '读书');

    expect(store.collectionCounts, isEmpty);
    expect(identical(store.collectionCounts, collectionsBefore), isFalse);
  });

  test('category path cache invalidates after an item category changes',
      () async {
    final local = _FakeLocalStore();
    final repo = ItemRepository(local: local);
    final store = ClipStore(repository: repo);
    await local.saveItems([_item('i1', categoryPath: '技术')]);
    await store.load();

    final pathsBefore = store.categoryPaths;
    expect(pathsBefore, ['技术']);

    final item = await repo.getById('i1');
    await repo.update(item!.copyWith(categoryPath: '技术/AI'));
    await store.load();

    expect(store.categoryPaths, ['技术/AI']);
    expect(identical(store.categoryPaths, pathsBefore), isFalse);
  });
}
