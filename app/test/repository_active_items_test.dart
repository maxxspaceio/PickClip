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

ClipItem _item(String id, {List<String> tags = const []}) {
  final now = DateTime.now().toUtc();
  return ClipItem(
    id: id,
    userId: 'user-1',
    canonicalUrl: 'https://example.com/$id',
    url: 'https://example.com/$id',
    title: 'Sample $id',
    tagIds: tags,
    clippedAt: now,
    createdAt: now,
    updatedAt: now,
  );
}

void main() {
  test('fetchAll and getById exclude soft-deleted items', () async {
    final local = _FakeLocalStore();
    final repo = ItemRepository(local: local);
    final active = _item('active');
    final deleted = _item('deleted').copyWith(deletedAt: DateTime.now().toUtc());
    await repo.add(active);
    await repo.add(deleted);

    final listed = await repo.fetchAll();
    expect(listed.map((e) => e.id), ['active']);

    expect(await repo.getById('active'), isNotNull);
    expect(await repo.getById('deleted'), isNull);
  });

  test('keyword search excludes soft-deleted items', () async {
    final local = _FakeLocalStore();
    final repo = ItemRepository(local: local);
    final active = _item('active');
    final deleted = _item('deleted').copyWith(deletedAt: DateTime.now().toUtc());
    await repo.add(active);
    await repo.add(deleted);

    final hits = repo.search(await local.loadItems(), 'Sample');
    expect(hits.map((e) => e.id), ['active']);
  });

  test('tag and collection counts exclude soft-deleted items', () async {
    final local = _FakeLocalStore();
    final repo = ItemRepository(local: local);
    final store = ClipStore(repository: repo);

    final active = _item('active', tags: const ['AI']);
    final deleted = _item('deleted', tags: const ['AI'])
        .copyWith(deletedAt: DateTime.now().toUtc());
    await repo.add(active);
    await repo.add(deleted);
    await store.load();

    expect(store.tagCounts, {'AI': 1});
    expect(store.categoryPaths, isEmpty);
    expect(store.collectionCounts, isEmpty);
  });
}
