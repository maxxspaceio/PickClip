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
      'local edit after a remote deletion survives and resurrects remotely',
      () async {
        final local = _FakeLocalStore();
        final deletionTime = DateTime.utc(2026, 12, 21, 9);
        final editedAfterDeletion = _item(
          'revived',
          updatedAt: DateTime.utc(2026, 12, 21, 10),
          content: '本地删除后又编辑的正文',
        );
        final tombstone = _item('revived', updatedAt: deletionTime).copyWith(
          deletedAt: deletionTime,
          updatedAt: deletionTime,
        );
        await local.upsert(editedAfterDeletion);

        final remote = _RecordingRemote(deletedItems: [tombstone]);
        final repo = ItemRepository(local: local, remote: remote);

        await repo.fetchChangedSinceLocalCursor();

        final cached = await local.getItemById('revived');
        expect(cached, isNotNull);
        expect(cached?.content, '本地删除后又编辑的正文');
        expect(cached?.isDeleted, isFalse);
        expect(remote.upsertedItems.map((e) => e.id), ['revived']);
        expect(remote.upsertedItems.single.deletedAt, isNull);
        expect(
          await local.readSyncMeta('item_deletion_cursor:anonymous'),
          deletionTime.millisecondsSinceEpoch,
        );
      },
    );

    test(
      'failed resurrection keeps the deletion cursor before the tombstone',
      () async {
        final local = _FakeLocalStore();
        final deletionTime = DateTime.utc(2026, 12, 21, 9);
        final editedAfterDeletion = _item(
          'revived',
          updatedAt: DateTime.utc(2026, 12, 21, 10),
        );
        final tombstone = _item('revived', updatedAt: deletionTime).copyWith(
          deletedAt: deletionTime,
          updatedAt: deletionTime,
        );
        await local.upsert(editedAfterDeletion);

        final remote = _RecordingRemote(deletedItems: [tombstone])
          ..failUpsert = true;
        final repo = ItemRepository(local: local, remote: remote);

        await repo.fetchChangedSinceLocalCursor();

        expect(await local.getItemById('revived'), isNotNull);
        expect(
          await local.readSyncMeta('item_deletion_cursor:anonymous'),
          isNull,
        );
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
      'failed tombstone retries until success and purges only after feed ack',
      () async {
        final local = _FakeLocalStore();
        final deletionTime = DateTime.utc(2026, 12, 21, 9);
        await local.upsert(_item('gone', updatedAt: deletionTime));

        final remote = _RecordingRemote(deletedItems: []);
        remote.failTombstone = true;
        final repo = ItemRepository(local: local, remote: remote);

        await repo.softDelete('gone');
        var rows = await local.loadItems();
        expect(rows.single.isDeleted, isTrue);
        expect(
          rows.single.metadata[ItemRepository.deleteSyncPendingMetadataKey],
          isTrue,
        );
        expect(remote.tombstoneCalls, 1);
        expect(repo.lastError, isA<StateError>());

        // A later pull retries the persisted marker even while the deletion
        // feed is empty. A failed retry keeps the marker and error state.
        await repo.fetchChangedSinceLocalCursor();
        expect(remote.tombstoneCalls, 2);
        rows = await local.loadItems();
        expect(
          rows.single.metadata[ItemRepository.deleteSyncPendingMetadataKey],
          isTrue,
        );

        remote.failTombstone = false;
        await repo.fetchChangedSinceLocalCursor();
        expect(remote.tombstoneCalls, 3);
        rows = await local.loadItems();
        expect(rows.single.isDeleted, isTrue);
        expect(
          rows.single.metadata[ItemRepository.deleteSyncPendingMetadataKey],
          isFalse,
        );
        final expectedCursor = rows.single.updatedAt.millisecondsSinceEpoch;
        // No deletion feed row means the local tombstone is retained.
        expect(
          await local.readSyncMeta('item_deletion_cursor:anonymous'),
          isNull,
        );

        // Once the remote deletion feed confirms the tombstone, the normal
        // cursor-gated purge removes the local row.
        remote.deletedItems = rows;
        await repo.fetchAll();
        expect(await local.loadItems(), isEmpty);
        expect(
          await local.readSyncMeta('item_deletion_cursor:anonymous'),
          expectedCursor,
        );
      },
    );

    test('successful tombstones do not retry, while legacy unmarked rows heal once', () async {
      final local = _FakeLocalStore();
      final deletionTime = DateTime.utc(2026, 12, 21, 9);
      await local.upsert(_item('synced'));
      await local.upsert(
        _item(
          'legacy',
          updatedAt: deletionTime,
        ).copyWith(deletedAt: deletionTime),
      );

      final remote = _RecordingRemote(deletedItems: []);
      final repo = ItemRepository(local: local, remote: remote);

      await repo.softDelete('synced');
      expect(remote.tombstoneCalls, 1);

      await repo.fetchChangedSinceLocalCursor();
      expect(remote.tombstoneCalls, 2);
      var rows = await local.loadItems();
      final synced = rows.firstWhere((e) => e.id == 'synced');
      final legacy = rows.firstWhere((e) => e.id == 'legacy');
      expect(
        synced.metadata[ItemRepository.deleteSyncPendingMetadataKey],
        isFalse,
      );
      expect(
        legacy.metadata[ItemRepository.deleteSyncPendingMetadataKey],
        isFalse,
      );

      // Both rows are now settled; an empty deletion feed must not cause
      // repeated tombstone RPCs on every pull.
      await repo.fetchChangedSinceLocalCursor();
      expect(remote.tombstoneCalls, 2);
    });

    test(
      'local-only deletions never request a remote tombstone retry',
      () async {
        final local = _FakeLocalStore();
        await local.upsert(
          _item('local').copyWith(metadata: const {'localOnly': true}),
        );
        final remote = _RecordingRemote();
        final repo = ItemRepository(local: local, remote: remote);

        await repo.softDelete('local');
        await repo.fetchChangedSinceLocalCursor();

        expect(remote.tombstoneCalls, 0);
        final row = (await local.loadItems()).single;
        expect(row.isDeleted, isTrue);
        expect(
          row.metadata.containsKey(ItemRepository.deleteSyncPendingMetadataKey),
          isFalse,
        );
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
  final List<ClipItem> upsertedItems = [];
  int? lastSinceMs;
  int? lastDeletedSinceMs;
  int tombstoneCalls = 0;
  bool failTombstone = false;
  bool failUpsert = false;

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
  Future<void> upsertItem(ClipItem item) async {
    if (failUpsert) throw StateError('upsert unavailable');
    upsertedItems.add(item);
  }

  @override
  Future<void> tombstone(String id) async {
    tombstoneCalls++;
    if (failTombstone) {
      throw StateError('tombstone unavailable');
    }
  }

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
