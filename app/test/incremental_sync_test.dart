import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_common_ffi.dart';
import 'package:pickclip/data/local/local_store.dart';
import 'package:pickclip/data/local/sqlite_local_store.dart';
import 'package:pickclip/data/models/clip_item.dart';
import 'package:pickclip/data/models/item_revision.dart';
import 'package:pickclip/data/remote/remote_item_store.dart';
import 'package:pickclip/data/remote/supabase_items_api.dart'
    show SemanticMatch;
import 'package:pickclip/data/repositories/item_repository.dart';

ClipItem _item(String id, {DateTime? updatedAt, String? content}) {
  final now = updatedAt ?? DateTime.utc(2026, 12, 21, 10);
  return ClipItem(
    id: id,
    userId: 'user-1',
    canonicalUrl: 'https://example.com/$id',
    url: 'https://example.com/$id',
    title: '文章 $id',
    excerpt: '摘要-$id',
    content: content ?? '正文-$id',
    clippedAt: now,
    createdAt: now,
    updatedAt: now,
  );
}

void main() {
  setUpAll(() => sqfliteFfiInit());

  Future<SqliteLocalStore> openInMemory() async {
    // Isolate the legacy JSON cache in a temp dir so stale cache rows from a
    // previous run do not leak into the in-memory test database.
    final tmp = await Directory.systemTemp.createTemp('pickclip-test-');
    return SqliteLocalStore.open(
      factory: databaseFactoryFfi,
      databasePath: ':memory:',
      jsonFallback: JsonLocalStore(directory: tmp),
    );
  }

  group('SQLite split metadata / body', () {
    test('sync metadata cursors persist across reads', () async {
      final store = await openInMemory();

      expect(await store.readSyncMeta('item_deletion_cursor:user-1'), isNull);
      await store.writeSyncMeta('item_deletion_cursor:user-1', 1766313600000);

      expect(
        await store.readSyncMeta('item_deletion_cursor:user-1'),
        1766313600000,
      );
      await store.writeSyncMeta('item_deletion_cursor:user-1', 1766317200000);
      expect(
        await store.readSyncMeta('item_deletion_cursor:user-1'),
        1766317200000,
      );
    });

    test('summary projection excludes body; full load keeps content', () async {
      final store = await openInMemory();
      await store.upsert(_item('a', content: '很长的正文内容'));

      final summaries = await store.loadItemSummaries();
      expect(summaries.length, 1);
      expect(summaries.first.id, 'a');
      expect(
        summaries.first.content,
        isNull,
        reason: 'list projection must not decode the body column',
      );

      final full = await store.loadItems();
      expect(full.first.content, '很长的正文内容');
    });

    test('getItemById reads the body for a single row', () async {
      final store = await openInMemory();
      await store.upsert(_item('a', content: '正文A'));
      await store.upsert(_item('b', content: '正文B'));

      final a = await store.getItemById('a');
      expect(a?.content, '正文A');
      expect(await store.getItemById('missing'), isNull);
    });

    test(
      'changed-since cursor tracks max and filters rows below the gap',
      () async {
        final store = await openInMemory();
        final older = DateTime.utc(2026, 12, 20, 8);
        final newer = DateTime.utc(2026, 12, 21, 8);
        await store.upsert(_item('old', updatedAt: older));
        await store.upsert(_item('new', updatedAt: newer));

        final latest = await store.latestUpdatedAtMs();
        expect(latest, greaterThan(older.millisecondsSinceEpoch));

        // Cursor between the two stamps: only the newer row qualifies.
        final gap = older.millisecondsSinceEpoch + 1;
        final changed = await store.loadItemsChangedSince(gap);
        final changedIds = changed.map((e) => e.id).toSet();
        expect(changedIds, contains('new'));
        expect(changedIds, isNot(contains('old')));
      },
    );

    test(
      'inclusive cursor replays rows stamped the same millisecond',
      () async {
        final store = await openInMemory();
        final stamp = DateTime.utc(2026, 12, 21, 8, 0, 0, 500);
        await store.upsert(_item('first', updatedAt: stamp));
        await store.upsert(_item('second', updatedAt: stamp));

        // Cursor equals the shared stamp (what latestUpdatedAtMs returns on a
        // clean cache); the inclusive boundary must still return both rows.
        final cursor = stamp.millisecondsSinceEpoch;
        final changed = await store.loadItemsChangedSince(cursor);
        final changedIds = changed.map((e) => e.id).toSet();

        // Strict `>` would drop the second same-ms row; inclusive keeps both.
        expect(changedIds, containsAll(['first', 'second']));

        // Replaying the same rows a second time must not duplicate local rows.
        await store.upsert(_item('first', updatedAt: stamp));
        await store.upsert(_item('second', updatedAt: stamp));
        final all = await store.loadItems();
        final replay = all.where((e) => e.id == 'first' || e.id == 'second');
        expect(replay.map((e) => e.id).toSet(), {'first', 'second'});
        expect(replay.length, 2);
      },
    );

    test('sync bases are read and written in batches', () async {
      final store = await openInMemory();
      final a = _item('a');
      final b = _item('b');
      await store.saveSyncBases([a, b]);

      final bases = await store.loadSyncBases(['a', 'b', 'missing']);
      expect(bases.keys, {'a', 'b'});
      expect(bases['a']?.id, 'a');
      expect(bases['b']?.id, 'b');
    });
  });

  group('Repository incremental pull', () {
    test(
      'fetchChangedSinceLocalCursor forwards cursor and merges new rows',
      () async {
        final local = _FakeLocalStore();
        final remote = _RecordingRemote(remoteItems: [_item('remote-1')]);
        final repo = ItemRepository(local: local, remote: remote);

        final first = await repo.fetchChangedSinceLocalCursor();
        // Empty local cache: first sync pulls without a cursor.
        expect(remote.lastSinceMs, isNull);
        expect(first.map((e) => e.id), contains('remote-1'));

        // Second pull: local cursor is now set, remote receives the cursor.
        remote.remoteItems = [_item('remote-2')];
        await repo.fetchChangedSinceLocalCursor();
        expect(remote.lastSinceMs, greaterThan(0));

        final cached = await local.loadItems();
        expect(cached.map((e) => e.id).toSet(), {'remote-1', 'remote-2'});
      },
    );

    test(
      'replaying an already-cached row across pulls keeps a single local copy',
      () async {
        final local = _FakeLocalStore();
        final remote = _RecordingRemote(remoteItems: [_item('shared')]);
        final repo = ItemRepository(local: local, remote: remote);

        await repo.fetchChangedSinceLocalCursor();
        // The remote replays the same row on the next incremental pull.
        await repo.fetchChangedSinceLocalCursor();

        final cached = await local.loadItems();
        expect(cached.map((e) => e.id).toSet(), {'shared'});
        expect(cached.length, 1);
      },
    );

    test(
      'remote tombstones purge the stale local copy while active rows stay',
      () async {
        final local = _FakeLocalStore();
        final gone = _item('gone')
            .copyWith(deletedAt: DateTime.utc(2026, 12, 21, 9));
        await local.upsert(gone);
        await local.upsert(_item('keep'));

        final remote = _RecordingRemote(
          remoteItems: [_item('keep')],
          deletedItems: [gone],
        );
        final repo = ItemRepository(local: local, remote: remote);

        await repo.fetchChangedSinceLocalCursor();

        final cached = await local.loadItems();
        expect(cached.map((e) => e.id).toSet(), {'keep'});
        expect(cached.any((e) => e.id == 'gone'), isFalse);
      },
    );

    test(
      'tombstone reconciliation is idempotent across repeated pulls',
      () async {
        final local = _FakeLocalStore();
        final gone = _item('gone')
            .copyWith(deletedAt: DateTime.utc(2026, 12, 21, 9));
        await local.upsert(gone);

        final remote = _RecordingRemote(remoteItems: [], deletedItems: [gone]);
        final repo = ItemRepository(local: local, remote: remote);

        await repo.fetchChangedSinceLocalCursor();
        // Second pull replays the same deletion feed; the missing row is a
        // no-op and the cache must not gain a duplicate or throw.
        await repo.fetchChangedSinceLocalCursor();

        final cached = await local.loadItems();
        expect(cached, isEmpty);
      },
    );

    test(
      'deletion feed uses and advances a persisted per-user cursor',
      () async {
        final local = _FakeLocalStore();
        final deletionTime = DateTime.utc(2026, 12, 21, 9);
        final gone = _item(
          'gone',
          updatedAt: deletionTime,
        ).copyWith(deletedAt: deletionTime);
        final deletionCursorMs = gone.updatedAt.millisecondsSinceEpoch;
        await local.upsert(gone);
        const cursorKey = 'item_deletion_cursor:anonymous';
        await local.writeSyncMeta(cursorKey, 1);

        final remote = _RecordingRemote(deletedItems: [gone]);
        final repo = ItemRepository(local: local, remote: remote);

        await repo.fetchChangedSinceLocalCursor();

        expect(remote.lastDeletedSinceMs, 1);
        expect(await local.readSyncMeta(cursorKey), deletionCursorMs);
        expect(await local.getItemById('gone'), isNull);

        // Once the feed is empty, the stored cursor remains and subsequent
        // pulls do not fall back to the full tombstone feed.
        remote.deletedItems = [];
        await repo.fetchChangedSinceLocalCursor();
        expect(remote.lastDeletedSinceMs, deletionCursorMs);
        expect(await local.readSyncMeta(cursorKey), deletionCursorMs);
      },
    );

    test(
      'fetchAll reconciles remote tombstones through the full pull path',
      () async {
        final local = _FakeLocalStore();
        final gone = _item('gone')
            .copyWith(deletedAt: DateTime.utc(2026, 12, 21, 9));
        await local.upsert(gone);
        await local.upsert(_item('keep'));

        final remote = _RecordingRemote(
          remoteItems: [_item('keep')],
          deletedItems: [gone],
        );
        final repo = ItemRepository(local: local, remote: remote);

        final result = await repo.fetchAll();
        expect(result.map((e) => e.id).toSet(), {'keep'});
        final cached = await local.loadItems();
        expect(cached.map((e) => e.id).toSet(), {'keep'});
      },
    );
  });
}

class _FakeLocalStore extends LocalStore {
  final Map<String, ClipItem> _rows = {};
  final Map<String, List<ItemRevision>> _revisions = {};
  final Map<String, int> syncMeta = {};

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
  Future<void> deleteRevisions(String itemId) async =>
      _revisions.remove(itemId);

  @override
  Future<List<String>> searchFts(String query, {int limit = 50}) async =>
      const [];

  @override
  Future<int?> readSyncMeta(String key) async => syncMeta[key];

  @override
  Future<void> writeSyncMeta(String key, int value) async {
    syncMeta[key] = value;
  }
}

class _RecordingRemote extends RemoteItemStore {
  _RecordingRemote({List<ClipItem>? remoteItems, List<ClipItem>? deletedItems})
    : remoteItems = remoteItems ?? const [],
      deletedItems = deletedItems ?? [];

  List<ClipItem> remoteItems;
  List<ClipItem> deletedItems;
  int? lastSinceMs;
  int? lastDeletedSinceMs;

  @override
  Future<List<ClipItem>> fetchItems({int? sinceMs}) async {
    lastSinceMs = sinceMs;
    return [...remoteItems];
  }

  @override
  Future<List<ClipItem>> fetchDeletedItems({int? sinceMs}) async {
    lastDeletedSinceMs = sinceMs;
    if (sinceMs == null) return [...deletedItems];
    final cursor = DateTime.fromMillisecondsSinceEpoch(sinceMs, isUtc: true);
    return deletedItems
        .where((item) => !item.updatedAt.isBefore(cursor))
        .toList();
  }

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
  }) async => [];

  @override
  Future<void> upsertRevision(ItemRevision revision) async {}

  @override
  Future<List<ItemRevision>> fetchRevisions() async => [];
}
