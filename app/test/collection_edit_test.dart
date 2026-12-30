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
  Future<List<ItemRevision>> loadRevisions(String itemId) async {
    final list = _revisions[itemId] ?? [];
    return [...list]..sort((a, b) => b.revision.compareTo(a.revision));
  }

  @override
  Future<void> deleteRevisions(String itemId) async => _revisions.remove(itemId);

  @override
  Future<List<String>> searchFts(String query, {int limit = 50}) async => const [];
}

ClipItem _item(String id) {
  final now = DateTime.now().toUtc();
  return ClipItem(
    id: id,
    userId: 'user-1',
    canonicalUrl: 'https://example.com/$id',
    url: 'https://example.com/$id',
    title: 'Sample $id',
    clippedAt: now,
    createdAt: now,
    updatedAt: now,
  );
}

void main() {
  test('normalizeCollectionNames trims, drops empties and dedupes', () {
    expect(
      ClipStore.normalizeCollectionNames(['读书', '  读书 ', '工作', '', '  ']),
      ['读书', '工作'],
    );
  });

  test('setItemCollections persists normalized names and updates counts', () async {
    final local = _FakeLocalStore();
    final repo = ItemRepository(local: local);
    final store = ClipStore(repository: repo);

    await repo.add(_item('item-1'));
    await store.load();

    await store.setItemCollections('item-1', ['读书', '  读书 ', '工作', '']);

    expect(store.collectionCounts, {'读书': 1, '工作': 1});
    final reloaded = await repo.getById('item-1');
    expect(reloaded?.collectionIds, ['读书', '工作']);
  });

  test('setItemCollections on unknown id is a no-op', () async {
    final local = _FakeLocalStore();
    final repo = ItemRepository(local: local);
    final store = ClipStore(repository: repo);

    await store.setItemCollections('missing', ['读书']);
    expect(store.collectionCounts, isEmpty);
  });

  test('replacing collections removes the old ones', () async {
    final local = _FakeLocalStore();
    final repo = ItemRepository(local: local);
    final store = ClipStore(repository: repo);

    await repo.add(_item('item-1'));
    await store.load();
    await store.setItemCollections('item-1', ['读书', '工作']);
    await store.setItemCollections('item-1', ['工作']);

    expect(store.collectionCounts, {'工作': 1});
    final reloaded = await repo.getById('item-1');
    expect(reloaded?.collectionIds, ['工作']);
  });

  ClipItem colItem(String id, List<String> collections,
      {List<String> tags = const [], bool deleted = false}) {
    final now = DateTime.now().toUtc();
    return ClipItem(
      id: id,
      userId: 'user-1',
      canonicalUrl: 'https://example.com/$id',
      url: 'https://example.com/$id',
      title: 'Sample $id',
      collectionIds: collections,
      tagIds: tags,
      clippedAt: now,
      createdAt: now,
      updatedAt: now,
      deletedAt: deleted ? now : null,
    );
  }

  test('renameCollection relinks every active item and follows the filter',
      () async {
    final local = _FakeLocalStore();
    final repo = ItemRepository(local: local);
    final store = ClipStore(repository: repo);
    await local.saveItems([
      colItem('i1', ['读书', '工作']),
      colItem('i2', ['读书']),
      colItem('i3', ['设计']),
    ]);
    await store.load();
    store.setCollectionFilter('读书');

    await store.renameCollection('读书', '阅读');

    expect(store.activeCollection, '阅读');
    expect(store.collectionCounts, {'阅读': 2, '工作': 1, '设计': 1});
    expect((await repo.getById('i1'))?.collectionIds, ['阅读', '工作']);
    expect((await repo.getById('i2'))?.collectionIds, ['阅读']);
    expect((await repo.getById('i3'))?.collectionIds, ['设计']);
  });

  test('renameCollection merges into an existing label without duplicates',
      () async {
    final local = _FakeLocalStore();
    final repo = ItemRepository(local: local);
    final store = ClipStore(repository: repo);
    await local.saveItems([
      colItem('i1', ['读书', '阅读']),
      colItem('i2', ['读书']),
    ]);
    await store.load();

    await store.renameCollection('读书', '阅读');

    expect(store.collectionCounts, {'阅读': 2});
    expect((await repo.getById('i1'))?.collectionIds, ['阅读']);
    expect((await repo.getById('i2'))?.collectionIds, ['阅读']);
  });

  test('deleteCollection unlinks the label and clears the matching filter',
      () async {
    final local = _FakeLocalStore();
    final repo = ItemRepository(local: local);
    final store = ClipStore(repository: repo);
    await local.saveItems([
      colItem('i1', ['读书', '工作']),
      colItem('i2', ['读书']),
      colItem('i4', ['读书'], deleted: true),
    ]);
    await store.load();
    store.setCollectionFilter('读书');

    await store.deleteCollection('读书');

    expect(store.activeCollection, isNull);
    expect(store.collectionCounts, {'工作': 1});
    expect((await repo.getById('i1'))?.collectionIds, ['工作']);
    expect((await repo.getById('i2'))?.collectionIds, isEmpty);
    // Tombstoned rows are left untouched.
    expect(local._rows['i4']?.collectionIds, ['读书']);
  });

  test('blank or equal collection rename is a no-op', () async {
    final local = _FakeLocalStore();
    final repo = ItemRepository(local: local);
    final store = ClipStore(repository: repo);
    await local.saveItems([colItem('i1', ['读书'])]);
    await store.load();

    await store.renameCollection('  ', '工作');
    await store.renameCollection('读书', '读书');

    expect(store.collectionCounts, {'读书': 1});
    expect((await repo.getById('i1'))?.collectionIds, ['读书']);
  });

  test('renameCollection keeps an unrelated active tag filter and narrows on the new collection',
      () async {
    final local = _FakeLocalStore();
    final repo = ItemRepository(local: local);
    final store = ClipStore(repository: repo);
    await local.saveItems([
      colItem('i1', ['读书'], tags: ['AI']),
      colItem('i2', ['工作'], tags: ['AI']),
    ]);
    await store.load();
    store.setCollectionFilter('读书');
    store.setTagFilter('AI');

    await store.renameCollection('读书', '阅读');

    expect(store.activeCollection, '阅读');
    // The unrelated tag filter survives the collection rename.
    expect(store.activeTag, 'AI');
    expect(store.collectionCounts, {'阅读': 1, '工作': 1});
    expect(store.tagCounts, {'AI': 2});
    expect(store.filtered.map((e) => e.id).toList(), ['i1']);
  });

  test('deleteCollection on an absent label leaves counts and the active filter intact',
      () async {
    final local = _FakeLocalStore();
    final repo = ItemRepository(local: local);
    final store = ClipStore(repository: repo);
    await local.saveItems([colItem('i1', ['读书'])]);
    await store.load();
    store.setCollectionFilter('读书');

    await store.deleteCollection('不存在');

    expect(store.activeCollection, '读书');
    expect(store.collectionCounts, {'读书': 1});
    expect((await repo.getById('i1'))?.collectionIds, ['读书']);
  });

  test('renameCollection matches case/whitespace variants and follows a '
      'case-variant filter', () async {
    final local = _FakeLocalStore();
    final repo = ItemRepository(local: local);
    final store = ClipStore(repository: repo);
    await local.saveItems([
      colItem('i1', ['Work', '工作']),
      colItem('i2', ['Work ']),
      colItem('i3', ['设计']),
    ]);
    await store.load();
    // Filter spelling differs in case/whitespace from the stored labels.
    store.setCollectionFilter('  work ');

    await store.renameCollection('work', '阅读');

    expect(store.activeCollection, '阅读');
    expect(store.collectionCounts, {'阅读': 2, '工作': 1, '设计': 1});
    expect((await repo.getById('i1'))?.collectionIds, ['阅读', '工作']);
    expect((await repo.getById('i2'))?.collectionIds, ['阅读']);
    expect((await repo.getById('i3'))?.collectionIds, ['设计']);
  });

  test('deleteCollection removes case/whitespace-variant links and clears '
      'the matching filter', () async {
    final local = _FakeLocalStore();
    final repo = ItemRepository(local: local);
    final store = ClipStore(repository: repo);
    await local.saveItems([
      colItem('i1', ['Work', '工作']),
      colItem('i2', [' work ']),
    ]);
    await store.load();
    store.setCollectionFilter('WORK');

    await store.deleteCollection('work');

    expect(store.activeCollection, isNull);
    expect(store.collectionCounts, {'工作': 1});
    expect((await repo.getById('i1'))?.collectionIds, ['工作']);
    expect((await repo.getById('i2'))?.collectionIds, isEmpty);
  });

  test('renameCollection merges a case-variant collision into one label',
      () async {
    final local = _FakeLocalStore();
    final repo = ItemRepository(local: local);
    final store = ClipStore(repository: repo);
    await local.saveItems([
      colItem('i1', ['工作', 'Work']),
      colItem('i2', ['读书', '阅读']),
    ]);
    await store.load();

    await store.renameCollection('工作', 'Work');
    await store.renameCollection('读书', ' 阅读 ');

    expect(store.collectionCounts, {'Work': 1, '阅读': 1});
    expect((await repo.getById('i1'))?.collectionIds, ['Work']);
    expect((await repo.getById('i2'))?.collectionIds, ['阅读']);
  });

  test('addCollectionToItem keeps existing links and de-duplicates case variants',
      () async {
    final local = _FakeLocalStore();
    final repo = ItemRepository(local: local);
    final store = ClipStore(repository: repo);
    await local.saveItems([colItem('i1', ['读书'])]);
    await store.load();

    // Case-insensitive duplicate keeps the first stored spelling.
    await store.addCollectionToItem('i1', ' 读书 ');
    expect((await repo.getById('i1'))?.collectionIds, ['读书']);

    await store.addCollectionToItem('i1', '工作');
    expect((await repo.getById('i1'))?.collectionIds, ['读书', '工作']);

    // Blank label and an unknown item id are no-ops.
    await store.addCollectionToItem('i1', '   ');
    await store.addCollectionToItem('missing', '工作');
    expect(store.collectionCounts, {'读书': 1, '工作': 1});
  });

  test('removeCollectionFromItem unlinks one link and keeps the rest', () async {
    final local = _FakeLocalStore();
    final repo = ItemRepository(local: local);
    final store = ClipStore(repository: repo);
    await local.saveItems([colItem('i1', ['读书', '工作'])]);
    await store.load();

    await store.removeCollectionFromItem('i1', '读书');
    expect((await repo.getById('i1'))?.collectionIds, ['工作']);

    // Removing an absent or blank label leaves the row untouched.
    await store.removeCollectionFromItem('i1', '不存在');
    await store.removeCollectionFromItem('missing', '工作');
    expect(store.collectionCounts, {'工作': 1});
  });
}
