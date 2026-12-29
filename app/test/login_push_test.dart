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
  final List<ClipItem> upserted = [];
  final Set<String> failIds = {};

  @override
  Future<List<ClipItem>> fetchItems({int? sinceMs}) async => [];

  @override
  Future<void> upsertItem(ClipItem item) async {
    if (failIds.contains(item.id)) throw Exception('network down');
    upserted.add(item);
  }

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
  Future<void> upsertRevision(ItemRevision revision) async {}

  @override
  Future<List<ItemRevision>> fetchRevisions() async => [];
}

ClipItem _item(String id, String userId) {
  final now = DateTime.now().toUtc();
  return ClipItem(
    id: id,
    userId: userId,
    canonicalUrl: 'https://example.com/$id',
    url: 'https://example.com/$id',
    title: '文章 $id',
    clippedAt: now,
    createdAt: now,
    updatedAt: now,
  );
}

void main() {
  test('local-only items are reassigned to the signed-in user and pushed',
      () async {
    final local = _FakeLocalStore();
    final remote = _FakeRemote();
    await local.saveItems([
      _item('offline-1', 'local-user'),
      _item('offline-2', 'local-user'),
      _item('already-synced', 'user-1'),
    ]);
    final repo = ItemRepository(local: local, remote: remote);

    final pushed = await repo.pushLocalToRemote('user-1');

    expect(pushed, 2);
    expect(remote.upserted.map((e) => e.id), ['offline-1', 'offline-2']);
    expect(remote.upserted.every((e) => e.userId == 'user-1'), true);
    // Local cache updated with the reassigned userId.
    final cached = await local.loadItems();
    final byId = {for (final e in cached) e.id: e};
    expect(byId['offline-1']!.userId, 'user-1');
    expect(byId['offline-2']!.userId, 'user-1');
    expect(byId['already-synced']!.userId, 'user-1');
  });

  test('a failing item is skipped but others still push', () async {
    final local = _FakeLocalStore();
    final remote = _FakeRemote()..failIds.add('bad');
    await local.saveItems([
      _item('bad', 'local-user'),
      _item('good', 'local-user'),
    ]);
    final repo = ItemRepository(local: local, remote: remote);

    final pushed = await repo.pushLocalToRemote('user-1');

    expect(pushed, 1);
    expect(remote.upserted.map((e) => e.id), ['good']);
    expect(repo.lastError, isNotNull);
    // Failed item stays local-user so a later retry can push it.
    final cached = await local.loadItems();
    expect(cached.firstWhere((e) => e.id == 'bad').userId, 'local-user');
  });

  test('no remote configured returns 0 and does not throw', () async {
    final local = _FakeLocalStore();
    await local.saveItems([_item('offline-1', 'local-user')]);
    final repo = ItemRepository(local: local);

    final pushed = await repo.pushLocalToRemote('user-1');

    expect(pushed, 0);
  });

  test('push is idempotent: already-synced items are not re-upserted', () async {
    final local = _FakeLocalStore();
    final remote = _FakeRemote();
    await local.saveItems([_item('synced', 'user-1')]);
    final repo = ItemRepository(local: local, remote: remote);

    final pushed = await repo.pushLocalToRemote('user-1');

    expect(pushed, 0);
    expect(remote.upserted, isEmpty);
  });

  test('soft-deleted local items are not pushed to the remote', () async {
    final local = _FakeLocalStore();
    final remote = _FakeRemote();
    final deleted = _item('gone', 'local-user').copyWith(
      deletedAt: DateTime.now().toUtc(),
    );
    await local.saveItems([
      _item('offline-1', 'local-user'),
      deleted,
    ]);
    final repo = ItemRepository(local: local, remote: remote);

    final pushed = await repo.pushLocalToRemote('user-1');

    expect(pushed, 1);
    expect(remote.upserted.map((e) => e.id), ['offline-1']);
    // The tombstoned row keeps its local-user id and must not be resurrected.
    final cached = await local.loadItems();
    expect(cached.firstWhere((e) => e.id == 'gone').userId, 'local-user');
  });
}
