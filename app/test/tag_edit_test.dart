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
  test('setItemTags persists normalized tags and dedupes', () async {
    final local = _FakeLocalStore();
    final repo = ItemRepository(local: local);
    final store = ClipStore(repository: repo);

    await repo.add(_item('item-1'));
    await store.load();

    await store.setItemTags('item-1', ['AI', '  AI ', '设计', '', '  ']);

    final reloaded = await repo.getById('item-1');
    expect(reloaded?.tagIds, ['AI', '设计']);
  });

  test('setItemTags on unknown id is a no-op', () async {
    final local = _FakeLocalStore();
    final repo = ItemRepository(local: local);
    final store = ClipStore(repository: repo);

    await store.setItemTags('missing', ['AI']);
    expect(await repo.getById('missing'), isNull);
  });

  test('replacing tags removes the old ones', () async {
    final local = _FakeLocalStore();
    final repo = ItemRepository(local: local);
    final store = ClipStore(repository: repo);

    await repo.add(_item('item-1'));
    await store.load();
    await store.setItemTags('item-1', ['AI', '设计']);
    await store.setItemTags('item-1', ['设计']);

    final reloaded = await repo.getById('item-1');
    expect(reloaded?.tagIds, ['设计']);
  });

  ClipItem tagItem(String id, List<String> tags,
      {List<String> collections = const [], bool deleted = false}) {
    final now = DateTime.now().toUtc();
    return ClipItem(
      id: id,
      userId: 'user-1',
      canonicalUrl: 'https://example.com/$id',
      url: 'https://example.com/$id',
      title: 'Sample $id',
      tagIds: tags,
      collectionIds: collections,
      clippedAt: now,
      createdAt: now,
      updatedAt: now,
      deletedAt: deleted ? now : null,
    );
  }

  test('renameTag relinks every active item and follows the filter', () async {
    final local = _FakeLocalStore();
    final repo = ItemRepository(local: local);
    final store = ClipStore(repository: repo);
    await local.saveItems([
      tagItem('i1', ['AI', '设计']),
      tagItem('i2', ['AI']),
      tagItem('i3', ['阅读']),
    ]);
    await store.load();
    store.setTagFilter('AI');

    await store.renameTag('AI', '智能');

    expect(store.activeTag, '智能');
    expect(store.tagCounts, {'智能': 2, '设计': 1, '阅读': 1});
    expect((await repo.getById('i1'))?.tagIds, ['智能', '设计']);
    expect((await repo.getById('i2'))?.tagIds, ['智能']);
    expect((await repo.getById('i3'))?.tagIds, ['阅读']);
  });

  test('renameTag merges into an existing tag without duplicates', () async {
    final local = _FakeLocalStore();
    final repo = ItemRepository(local: local);
    final store = ClipStore(repository: repo);
    await local.saveItems([
      tagItem('i1', ['AI', '智能']),
      tagItem('i2', ['AI']),
    ]);
    await store.load();

    await store.renameTag('AI', '智能');

    expect(store.tagCounts, {'智能': 2});
    expect((await repo.getById('i1'))?.tagIds, ['智能']);
    expect((await repo.getById('i2'))?.tagIds, ['智能']);
  });

  test('deleteTag unlinks the tag and clears the matching filter', () async {
    final local = _FakeLocalStore();
    final repo = ItemRepository(local: local);
    final store = ClipStore(repository: repo);
    await local.saveItems([
      tagItem('i1', ['AI', '设计']),
      tagItem('i2', ['AI']),
      tagItem('i4', ['AI'], deleted: true),
    ]);
    await store.load();
    store.setTagFilter('AI');

    await store.deleteTag('AI');

    expect(store.activeTag, isNull);
    expect(store.tagCounts, {'设计': 1});
    expect((await repo.getById('i1'))?.tagIds, ['设计']);
    expect((await repo.getById('i2'))?.tagIds, isEmpty);
    // Tombstoned rows are left untouched.
    expect(local._rows['i4']?.tagIds, ['AI']);
  });

  test('renameTag matches case/whitespace variants and follows a '
      'case-variant filter', () async {
    final local = _FakeLocalStore();
    final repo = ItemRepository(local: local);
    final store = ClipStore(repository: repo);
    await local.saveItems([
      tagItem('i1', ['AI', '设计']),
      tagItem('i2', [' ai ']),
    ]);
    await store.load();
    store.setTagFilter('ai');

    await store.renameTag('AI', '智能');

    expect(store.activeTag, '智能');
    expect(store.tagCounts, {'智能': 2, '设计': 1});
    expect((await repo.getById('i1'))?.tagIds, ['智能', '设计']);
    expect((await repo.getById('i2'))?.tagIds, ['智能']);
  });

  test('deleteTag removes case/whitespace-variant links and clears the '
      'matching filter', () async {
    final local = _FakeLocalStore();
    final repo = ItemRepository(local: local);
    final store = ClipStore(repository: repo);
    await local.saveItems([
      tagItem('i1', ['AI', '设计']),
      tagItem('i2', ['ai']),
    ]);
    await store.load();
    store.setTagFilter('  AI ');

    await store.deleteTag('ai');

    expect(store.activeTag, isNull);
    expect(store.tagCounts, {'设计': 1});
    expect((await repo.getById('i1'))?.tagIds, ['设计']);
    expect((await repo.getById('i2'))?.tagIds, isEmpty);
  });

  test('blank or equal tag rename is a no-op', () async {
    final local = _FakeLocalStore();
    final repo = ItemRepository(local: local);
    final store = ClipStore(repository: repo);
    await local.saveItems([tagItem('i1', ['AI'])]);
    await store.load();

    await store.renameTag('  ', '设计');
    await store.renameTag('AI', 'AI');

    expect(store.tagCounts, {'AI': 1});
    expect((await repo.getById('i1'))?.tagIds, ['AI']);
  });

  test('renameTag keeps an unrelated active collection filter and narrows on the new tag',
      () async {
    final local = _FakeLocalStore();
    final repo = ItemRepository(local: local);
    final store = ClipStore(repository: repo);
    await local.saveItems([
      tagItem('i1', ['AI'], collections: ['阅读']),
      tagItem('i2', ['设计'], collections: ['阅读']),
    ]);
    await store.load();
    store.setTagFilter('AI');
    store.setCollectionFilter('阅读');

    await store.renameTag('AI', '智能');

    expect(store.activeTag, '智能');
    // The unrelated collection filter survives the tag rename.
    expect(store.activeCollection, '阅读');
    expect(store.tagCounts, {'智能': 1, '设计': 1});
    expect(store.collectionCounts, {'阅读': 2});
    expect(store.filtered.map((e) => e.id).toList(), ['i1']);
  });

  test('deleteTag on an absent label leaves counts and the active filter intact',
      () async {
    final local = _FakeLocalStore();
    final repo = ItemRepository(local: local);
    final store = ClipStore(repository: repo);
    await local.saveItems([tagItem('i1', ['AI'])]);
    await store.load();
    store.setTagFilter('AI');

    await store.deleteTag('不存在');

    expect(store.activeTag, 'AI');
    expect(store.tagCounts, {'AI': 1});
    expect((await repo.getById('i1'))?.tagIds, ['AI']);
  });

  test('addTagToItem keeps existing tags and de-duplicates case variants',
      () async {
    final local = _FakeLocalStore();
    final repo = ItemRepository(local: local);
    final store = ClipStore(repository: repo);
    await local.saveItems([tagItem('i1', ['AI'])]);
    await store.load();

    // Case-insensitive duplicate keeps the first stored spelling.
    await store.addTagToItem('i1', '  ai ');
    expect((await repo.getById('i1'))?.tagIds, ['AI']);

    await store.addTagToItem('i1', '设计');
    expect((await repo.getById('i1'))?.tagIds, ['AI', '设计']);

    // Blank label and an unknown item id are no-ops.
    await store.addTagToItem('i1', '   ');
    await store.addTagToItem('missing', '设计');
    expect(store.tagCounts, {'AI': 1, '设计': 1});
  });

  test('removeTagFromItem unlinks one tag and keeps the rest', () async {
    final local = _FakeLocalStore();
    final repo = ItemRepository(local: local);
    final store = ClipStore(repository: repo);
    await local.saveItems([tagItem('i1', ['AI', '设计'])]);
    await store.load();

    await store.removeTagFromItem('i1', 'ai');
    expect((await repo.getById('i1'))?.tagIds, ['设计']);

    // Removing an absent or blank label leaves the row untouched.
    await store.removeTagFromItem('i1', '不存在');
    await store.removeTagFromItem('missing', '设计');
    expect(store.tagCounts, {'设计': 1});
  });
}
