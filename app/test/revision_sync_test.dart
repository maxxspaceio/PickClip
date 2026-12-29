import 'package:flutter_test/flutter_test.dart';
import 'package:pickclip/data/local/local_store.dart';
import 'package:pickclip/data/models/clip_item.dart';
import 'package:pickclip/data/models/item_revision.dart';
import 'package:pickclip/data/remote/remote_item_store.dart';
import 'package:pickclip/data/remote/supabase_items_api.dart' show SemanticMatch;
import 'package:pickclip/data/repositories/item_repository.dart';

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

class _FakeRemote extends RemoteItemStore {
  final List<ItemRevision> pushed = [];
  final List<ItemRevision> remoteRevisions = [];
  bool failRevisions = false;

  @override
  Future<List<ClipItem>> fetchItems({int? sinceMs}) async => [];

  @override
  Future<void> upsertItem(ClipItem item) async {}

  @override
  Future<void> tombstone(String id) async {}

  @override
  Future<void> upsertEmbedding({
    required String itemId,
    required List<double> vector,
    required String model,
    required int dims,
  }) async {}

  @override
  Future<List<SemanticMatch>> semanticSearch({
    required List<double> queryEmbedding,
    int matchCount = 20,
    double minSimilarity = 0.35,
  }) async =>
      [];

  @override
  Future<void> upsertRevision(ItemRevision revision) async {
    if (failRevisions) throw Exception('network down');
    pushed.add(revision);
    remoteRevisions.removeWhere((e) => e.id == revision.id);
    remoteRevisions.add(revision);
  }

  @override
  Future<List<ItemRevision>> fetchRevisions() async {
    if (failRevisions) throw Exception('network down');
    return [...remoteRevisions];
  }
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

ItemRevision _rev(String id, String itemId, int revision, String title) {
  return ItemRevision(
    id: id,
    itemId: itemId,
    revision: revision,
    snapshot: {'title': title},
    changedBy: 'local',
    createdAt: DateTime.now().toUtc(),
  );
}

void main() {
  group('ItemRepository revision sync', () {
    test('edit pushes the snapshot revision to the remote', () async {
      final local = _FakeLocalStore();
      final remote = _FakeRemote();
      final repo = ItemRepository(local: local, remote: remote);
      await repo.add(_item('item-1', '旧标题'));

      await repo.update(_item('item-1', '新标题'));

      expect(remote.pushed.length, 1);
      expect(remote.pushed.first.itemId, 'item-1');
      expect(remote.pushed.first.revision, 1);
      expect(remote.pushed.first.snapshot['title'], '旧标题');
    });

    test('syncRevisions merges remote-only revisions into local history',
        () async {
      final local = _FakeLocalStore();
      final remote = _FakeRemote();
      remote.remoteRevisions.add(_rev('remote-rev-1', 'item-1', 1, '远端旧标题'));
      await local.saveItems([_item('item-1', '当前标题')]);
      final repo = ItemRepository(local: local, remote: remote);

      final pushed = await repo.syncRevisions();

      expect(pushed, 0);
      final history = await local.loadRevisions('item-1');
      expect(history.any((e) => e.id == 'remote-rev-1'), true);
      expect(history.first.snapshot['title'], '远端旧标题');
    });

    test('syncRevisions backfills local-only revisions and is idempotent',
        () async {
      final local = _FakeLocalStore();
      final remote = _FakeRemote();
      final repo = ItemRepository(local: local, remote: remote);
      await repo.add(_item('item-1', '旧标题'));
      await repo.update(_item('item-1', '新标题'));
      // The edit already pushed once; simulate a failed/backfill scenario by
      // clearing the remote side and running reconciliation.
      remote.pushed.clear();
      remote.remoteRevisions.clear();

      final first = await repo.syncRevisions();
      expect(first, 1);
      expect(remote.pushed.length, 1);

      final second = await repo.syncRevisions();
      expect(second, 0);
      expect(remote.pushed.length, 1);
    });

    test('remote failure records lastError and returns 0 without throwing',
        () async {
      final local = _FakeLocalStore();
      final remote = _FakeRemote()..failRevisions = true;
      await local.saveItems([_item('item-1', '标题')]);
      final repo = ItemRepository(local: local, remote: remote);

      final pushed = await repo.syncRevisions();

      expect(pushed, 0);
      expect(repo.lastError, isNotNull);
    });

    test('no remote configured returns 0', () async {
      final local = _FakeLocalStore();
      final repo = ItemRepository(local: local);

      expect(await repo.syncRevisions(), 0);
    });

    test('revisions of soft-deleted items are not backfilled to the remote',
        () async {
      final local = _FakeLocalStore();
      final remote = _FakeRemote();
      final deleted =
          _item('gone', '已删除').copyWith(deletedAt: DateTime.now().toUtc());
      await local.saveItems([deleted]);
      await local.saveRevision(_rev('gone-rev-1', 'gone', 1, '旧标题'));
      final repo = ItemRepository(local: local, remote: remote);

      final pushed = await repo.syncRevisions();

      expect(pushed, 0);
      expect(remote.pushed, isEmpty);
    });

    test('revisions of local-only items are not backfilled to the remote',
        () async {
      final local = _FakeLocalStore();
      final remote = _FakeRemote();
      final localOnly = _item('offline', '仅本地剪藏')
          .copyWith(metadata: const {'localOnly': true});
      await local.saveItems([localOnly]);
      await local.saveRevision(_rev('offline-rev-1', 'offline', 1, '旧标题'));
      final repo = ItemRepository(local: local, remote: remote);

      final pushed = await repo.syncRevisions();

      expect(pushed, 0);
      expect(remote.pushed, isEmpty);
    });
  });
}
