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
}
