import 'package:flutter_test/flutter_test.dart';
import 'package:weaveclip/data/local/local_store.dart';
import 'package:weaveclip/data/models/clip_item.dart';
import 'package:weaveclip/data/models/item_revision.dart';
import 'package:weaveclip/data/repositories/item_repository.dart';
import 'package:weaveclip/state/clip_store.dart';

/// In-memory local store for unit tests.
class _FakeLocalStore implements LocalStore {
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
}
