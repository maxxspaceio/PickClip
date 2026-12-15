import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_common_ffi.dart';
import 'package:weaveclip/data/local/local_store.dart';
import 'package:weaveclip/data/local/sqlite_local_store.dart';
import 'package:weaveclip/data/models/clip_item.dart';
import 'package:weaveclip/data/models/item_revision.dart';
import 'package:weaveclip/data/repositories/item_repository.dart';

/// In-memory local store for repository-level tests.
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

ClipItem _item(String id, String title, {int revision = 1}) {
  final now = DateTime.now().toUtc();
  return ClipItem(
    id: id,
    userId: 'user-1',
    canonicalUrl: 'https://example.com/$id',
    url: 'https://example.com/$id',
    title: title,
    content: '正文-$id',
    clippedAt: now,
    createdAt: now,
    updatedAt: now,
    revision: revision,
  );
}

void main() {
  group('ItemRepository revision history', () {
    test('update snapshots the previous version and bumps revision', () async {
      final local = _FakeLocalStore();
      final repo = ItemRepository(local: local);
      await repo.add(_item('item-1', '旧标题'));

      await repo.update(_item('item-1', '新标题'));

      final current = await repo.getById('item-1');
      expect(current?.title, '新标题');
      expect(current?.revision, 2);

      final revisions = await repo.listRevisions('item-1');
      expect(revisions.length, 1);
      expect(revisions.first.revision, 1);
      expect(revisions.first.snapshot['title'], '旧标题');
    });

    test('unchanged update creates no snapshot', () async {
      final local = _FakeLocalStore();
      final repo = ItemRepository(local: local);
      await repo.add(_item('item-1', '标题'));

      await repo.update(_item('item-1', '标题'));

      expect(await repo.listRevisions('item-1'), isEmpty);
      final current = await repo.getById('item-1');
      expect(current?.revision, 1);
    });

    test('restore brings back the old title and keeps history', () async {
      final local = _FakeLocalStore();
      final repo = ItemRepository(local: local);
      await repo.add(_item('item-1', '旧标题'));
      await repo.update(_item('item-1', '新标题'));

      final revisions = await repo.listRevisions('item-1');
      final oldRevisionId = revisions.first.id;

      final restored = await repo.restoreRevision('item-1', oldRevisionId);
      expect(restored?.title, '旧标题');
      expect(restored?.revision, 3);

      final history = await repo.listRevisions('item-1');
      expect(history.length, 2);
      // The pre-restore state (新标题, revision 2) was snapshotted first.
      expect(history.first.snapshot['title'], '新标题');
      expect(history.first.revision, 2);
    });

    test('restore of a missing revision returns null', () async {
      final local = _FakeLocalStore();
      final repo = ItemRepository(local: local);
      await repo.add(_item('item-1', '标题'));

      expect(await repo.restoreRevision('item-1', 'nope'), isNull);
    });

    test('collection change snapshots and bumps revision', () async {
      final local = _FakeLocalStore();
      final repo = ItemRepository(local: local);
      await repo.add(_item('item-1', '标题'));

      await repo.update(_item('item-1', '标题').copyWith(collectionIds: ['读书']));

      final current = await repo.getById('item-1');
      expect(current?.collectionIds, ['读书']);
      expect(current?.revision, 2);
      final revisions = await repo.listRevisions('item-1');
      expect(revisions.length, 1);
      expect(revisions.first.snapshot['collections'], isEmpty);
    });
  });

  group('SqliteLocalStore revisions', () {
    setUpAll(() => sqfliteFfiInit());

    test('saveRevision and loadRevisions round-trip', () async {
      final store = await SqliteLocalStore.open(
        factory: databaseFactoryFfi,
        databasePath: ':memory:',
      );
      final now = DateTime.now().toUtc();
      await store.saveRevision(ItemRevision(
        id: 'rev-1',
        itemId: 'item-1',
        revision: 1,
        snapshot: {'title': '旧标题', 'tags': ['科技']},
        changedBy: 'local',
        createdAt: now,
      ));
      await store.saveRevision(ItemRevision(
        id: 'rev-2',
        itemId: 'item-1',
        revision: 2,
        snapshot: {'title': '新标题'},
        changedBy: 'local',
        createdAt: now,
      ));

      final loaded = await store.loadRevisions('item-1');
      expect(loaded.length, 2);
      expect(loaded.first.revision, 2); // newest first
      expect(loaded.last.snapshot['title'], '旧标题');
      expect(loaded.last.snapshot['tags'], ['科技']);

      await store.deleteRevisions('item-1');
      expect(await store.loadRevisions('item-1'), isEmpty);
    });
  });
}
