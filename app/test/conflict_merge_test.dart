import 'package:flutter_test/flutter_test.dart';
import 'package:pickclip/data/local/local_store.dart';
import 'package:pickclip/data/models/clip_item.dart';
import 'package:pickclip/data/models/item_revision.dart';
import 'package:pickclip/data/remote/remote_item_store.dart';
import 'package:pickclip/data/remote/supabase_items_api.dart' show SemanticMatch;
import 'package:pickclip/data/repositories/item_repository.dart';
import 'package:pickclip/data/sync/item_conflict_merger.dart';

class _FakeLocalStore extends LocalStore {
  final Map<String, ClipItem> _rows = {};
  final Map<String, List<ItemRevision>> _revisions = {};
  final Map<String, ClipItem> _bases = {};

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
    _bases.remove(id);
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
  Future<ClipItem?> loadSyncBase(String itemId) async => _bases[itemId];

  @override
  Future<void> saveSyncBase(ClipItem item) async => _bases[item.id] = item;

  @override
  Future<void> deleteSyncBase(String itemId) async => _bases.remove(itemId);

  @override
  Future<List<String>> searchFts(String query, {int limit = 50}) async => const [];
}

class _FakeRemote extends RemoteItemStore {
  final List<ClipItem> remoteItems = [];
  final List<ClipItem> upserted = [];

  /// When true, [upsertItem] throws to simulate a failed re-push so the
  /// repository can verify the sync base is retained rather than advanced.
  bool failUpsert = false;

  @override
  Future<List<ClipItem>> fetchItems({int? sinceMs}) async => [...remoteItems];

  @override
  Future<void> upsertItem(ClipItem item) async {
    if (failUpsert) throw StateError('remote upsert unavailable');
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

ClipItem _item(
  String id, {
  required DateTime updatedAt,
  String title = '标题',
  String? content,
  String? excerpt,
  String? categoryPath,
  List<String> tagIds = const [],
  List<String> collectionIds = const [],
  DateTime? deletedAt,
  int revision = 1,
}) {
  return ClipItem(
    id: id,
    userId: 'user-1',
    canonicalUrl: 'https://example.com/$id',
    url: 'https://example.com/$id',
    title: title,
    content: content,
    excerpt: excerpt,
    categoryPath: categoryPath,
    tagIds: tagIds,
    collectionIds: collectionIds,
    revision: revision,
    deletedAt: deletedAt,
    clippedAt: updatedAt,
    createdAt: updatedAt,
    updatedAt: updatedAt,
  );
}

void main() {
  group('ItemConflictMerger', () {
    test('remote newer wins and is not re-pushed', () {
      final base = DateTime.utc(2026, 12, 15, 10);
      final local = _item('i', updatedAt: base, title: '本地旧标题');
      final remote =
          _item('i', updatedAt: base.add(const Duration(hours: 2)), title: '远端新标题');

      final result = ItemConflictMerger.merge(local: local, remote: remote);

      expect(result.merged.title, '远端新标题');
      expect(result.localWon, false);
      expect(result.conflictFields, contains('title'));
    });

    test('local newer edit survives and is re-pushed', () {
      final base = DateTime.utc(2026, 12, 15, 10);
      final local =
          _item('i', updatedAt: base.add(const Duration(hours: 2)), title: '本地新标题');
      final remote = _item('i', updatedAt: base, title: '远端旧标题');

      final result = ItemConflictMerger.merge(local: local, remote: remote);

      expect(result.merged.title, '本地新标题');
      expect(result.localWon, true);
    });

    test('tags and collections are unioned', () {
      final base = DateTime.utc(2026, 12, 15, 10);
      final local = _item('i', updatedAt: base, tagIds: ['A'], collectionIds: ['C1']);
      final remote = _item('i',
          updatedAt: base.add(const Duration(hours: 1)),
          tagIds: ['B'],
          collectionIds: ['C2']);

      final result = ItemConflictMerger.merge(local: local, remote: remote);

      expect(result.merged.tagIds, ['A', 'B']);
      expect(result.merged.collectionIds, ['C1', 'C2']);
      expect(result.localWon, true);
    });

    test('remote tombstone older than local edit is applied', () {
      final base = DateTime.utc(2026, 12, 15, 10);
      final local = _item('i', updatedAt: base);
      final remote = _item('i',
          updatedAt: base.add(const Duration(hours: 1)),
          deletedAt: base.add(const Duration(hours: 1)));

      final result = ItemConflictMerger.merge(local: local, remote: remote);

      expect(result.merged.deletedAt, isNotNull);
      expect(result.localWon, false);
    });

    test('local edit after remote deletion survives and re-pushes', () {
      final base = DateTime.utc(2026, 12, 15, 10);
      final local =
          _item('i', updatedAt: base.add(const Duration(hours: 3)), title: '本地编辑');
      final remote = _item('i',
          updatedAt: base.add(const Duration(hours: 1)),
          deletedAt: base.add(const Duration(hours: 1)));

      final result = ItemConflictMerger.merge(local: local, remote: remote);

      expect(result.merged.deletedAt, isNull);
      expect(result.merged.title, '本地编辑');
      expect(result.localWon, true);
    });

    test('newer side null falls back to older non-null value', () {
      final base = DateTime.utc(2026, 12, 15, 10);
      final local = _item('i', updatedAt: base, excerpt: '本地摘要');
      final remote =
          _item('i', updatedAt: base.add(const Duration(hours: 1)), excerpt: null);

      final result = ItemConflictMerger.merge(local: local, remote: remote);

      expect(result.merged.excerpt, '本地摘要');
      expect(result.localWon, true);
    });
  });

  group('ItemRepository fetchAll merge', () {
    test('newer local edit survives remote pull and is re-pushed', () async {
      final local = _FakeLocalStore();
      final remote = _FakeRemote();
      final base = DateTime.utc(2026, 12, 15, 10);
      await local.saveItems([
        _item('i', updatedAt: base.add(const Duration(hours: 2)), title: '本地新标题'),
      ]);
      remote.remoteItems.add(
        _item('i', updatedAt: base, title: '远端旧标题'),
      );
      final repo = ItemRepository(local: local, remote: remote);

      final items = await repo.fetchAll();

      expect(items.first.title, '本地新标题');
      expect(remote.upserted.length, 1);
      expect(remote.upserted.first.title, '本地新标题');
    });

    test('remote-only item is inserted without re-push', () async {
      final local = _FakeLocalStore();
      final remote = _FakeRemote();
      final base = DateTime.utc(2026, 12, 15, 10);
      remote.remoteItems.add(_item('new', updatedAt: base, title: '远端新条目'));
      final repo = ItemRepository(local: local, remote: remote);

      final items = await repo.fetchAll();

      expect(items.any((e) => e.id == 'new'), true);
      expect(remote.upserted, isEmpty);
    });

    test('remote tombstone is retained locally, hidden from the active list, '
        'and deduped when replayed on a later pull', () async {
      final local = _FakeLocalStore();
      final remote = _FakeRemote();
      final t = DateTime.utc(2026, 12, 15, 10);
      remote.remoteItems.add(_item('tomb', updatedAt: t, deletedAt: t));
      final repo = ItemRepository(local: local, remote: remote);

      final active = await repo.fetchAll();
      expect(active.any((e) => e.id == 'tomb'), isFalse);

      // The soft-deleted row stays in the local cache (retained, not purged).
      final rows = await local.loadItems();
      expect(rows.length, 1);
      expect(rows.first.id, 'tomb');
      expect(rows.first.isDeleted, isTrue);

      // Replaying the same tombstone keeps a single retained local copy.
      await repo.fetchAll();
      final replayed = await local.loadItems();
      expect(replayed.length, 1);
      expect(replayed.first.id, 'tomb');
    });
  });

  group('ItemConflictMerger.mergeThreeWay', () {
    test('remote-only change wins, no re-push', () {
      final t = DateTime.utc(2026, 12, 15, 10);
      final base = _item('i', updatedAt: t, title: '基准标题');
      final local = _item('i', updatedAt: t, title: '基准标题');
      final remote =
          _item('i', updatedAt: t.add(const Duration(hours: 1)), title: '远端改标题');

      final result =
          ItemConflictMerger.mergeThreeWay(base: base, local: local, remote: remote);

      expect(result.merged.title, '远端改标题');
      expect(result.localWon, false);
      expect(result.conflictFields, isEmpty);
    });

    test('local-only change wins and is re-pushed', () {
      final t = DateTime.utc(2026, 12, 15, 10);
      final base = _item('i', updatedAt: t, title: '基准标题');
      final local =
          _item('i', updatedAt: t.add(const Duration(hours: 2)), title: '本地改标题');
      final remote = _item('i', updatedAt: t, title: '基准标题');

      final result =
          ItemConflictMerger.mergeThreeWay(base: base, local: local, remote: remote);

      expect(result.merged.title, '本地改标题');
      expect(result.localWon, true);
      expect(result.conflictFields, isEmpty);
    });

    test('both sides changed differently: conflict recorded, newer wins', () {
      final t = DateTime.utc(2026, 12, 15, 10);
      final base = _item('i', updatedAt: t, title: '基准标题');
      final local =
          _item('i', updatedAt: t.add(const Duration(hours: 2)), title: '本地改标题');
      final remote =
          _item('i', updatedAt: t.add(const Duration(hours: 1)), title: '远端改标题');

      final result =
          ItemConflictMerger.mergeThreeWay(base: base, local: local, remote: remote);

      expect(result.conflictFields, contains('title'));
      expect(result.merged.title, '本地改标题');
      expect(result.localWon, true);
    });

    test('both sides changed to the same value: no conflict, no re-push', () {
      final t = DateTime.utc(2026, 12, 15, 10);
      final base = _item('i', updatedAt: t, title: '基准标题');
      final local =
          _item('i', updatedAt: t.add(const Duration(hours: 2)), title: '同一新标题');
      final remote =
          _item('i', updatedAt: t.add(const Duration(hours: 1)), title: '同一新标题');

      final result =
          ItemConflictMerger.mergeThreeWay(base: base, local: local, remote: remote);

      expect(result.merged.title, '同一新标题');
      expect(result.conflictFields, isEmpty);
      expect(result.localWon, false);
    });

    test('remote tombstone with unchanged local is applied', () {
      final t = DateTime.utc(2026, 12, 15, 10);
      final base = _item('i', updatedAt: t, title: '基准标题');
      final local = _item('i', updatedAt: t, title: '基准标题');
      final remote = _item('i',
          updatedAt: t.add(const Duration(hours: 1)),
          deletedAt: t.add(const Duration(hours: 1)));

      final result =
          ItemConflictMerger.mergeThreeWay(base: base, local: local, remote: remote);

      expect(result.merged.deletedAt, isNotNull);
      expect(result.localWon, false);
    });

    test('remote tombstone after local edit survives and re-pushes', () {
      final t = DateTime.utc(2026, 12, 15, 10);
      final base = _item('i', updatedAt: t, title: '基准标题');
      final local =
          _item('i', updatedAt: t.add(const Duration(hours: 3)), title: '本地编辑');
      final remote = _item('i',
          updatedAt: t.add(const Duration(hours: 1)),
          deletedAt: t.add(const Duration(hours: 1)));

      final result =
          ItemConflictMerger.mergeThreeWay(base: base, local: local, remote: remote);

      expect(result.merged.deletedAt, isNull);
      expect(result.merged.title, '本地编辑');
      expect(result.localWon, true);
    });

    test('tags and collections are unioned', () {
      final t = DateTime.utc(2026, 12, 15, 10);
      final base = _item('i', updatedAt: t, tagIds: ['A'], collectionIds: ['C1']);
      final local = _item('i',
          updatedAt: t.add(const Duration(hours: 2)),
          tagIds: ['A', 'L'],
          collectionIds: ['C1', 'L']);
      final remote = _item('i',
          updatedAt: t.add(const Duration(hours: 1)),
          tagIds: ['A', 'R'],
          collectionIds: ['C1', 'R']);

      final result =
          ItemConflictMerger.mergeThreeWay(base: base, local: local, remote: remote);

      expect(result.merged.tagIds, ['A', 'L', 'R']);
      expect(result.merged.collectionIds, ['C1', 'L', 'R']);
    });
  });

  group('ItemRepository fetchAll with sync base', () {
    test('remote-only change wins, no push, base advanced', () async {
      final local = _FakeLocalStore();
      final remote = _FakeRemote();
      final t = DateTime.utc(2026, 12, 15, 10);
      await local.saveItems([_item('i', updatedAt: t, title: '基准标题')]);
      await local.saveSyncBase(_item('i', updatedAt: t, title: '基准标题'));
      remote.remoteItems.add(
          _item('i', updatedAt: t.add(const Duration(hours: 1)), title: '远端改标题'));
      final repo = ItemRepository(local: local, remote: remote);

      final items = await repo.fetchAll();

      expect(items.first.title, '远端改标题');
      expect(remote.upserted, isEmpty);
      final base = await local.loadSyncBase('i');
      expect(base?.title, '远端改标题');
    });

    test('local-only change is pushed and base advanced', () async {
      final local = _FakeLocalStore();
      final remote = _FakeRemote();
      final t = DateTime.utc(2026, 12, 15, 10);
      await local.saveItems([
        _item('i', updatedAt: t.add(const Duration(hours: 2)), title: '本地改标题'),
      ]);
      await local.saveSyncBase(_item('i', updatedAt: t, title: '基准标题'));
      remote.remoteItems.add(_item('i', updatedAt: t, title: '基准标题'));
      final repo = ItemRepository(local: local, remote: remote);

      final items = await repo.fetchAll();

      expect(items.first.title, '本地改标题');
      expect(remote.upserted.length, 1);
      expect(remote.upserted.first.title, '本地改标题');
      final base = await local.loadSyncBase('i');
      expect(base?.title, '本地改标题');
    });

    test('failed re-push retains the prior sync base so the next pull retries',
        () async {
      final local = _FakeLocalStore();
      final remote = _FakeRemote();
      final t = DateTime.utc(2026, 12, 15, 10);
      await local.saveItems([
        _item('i', updatedAt: t.add(const Duration(hours: 2)), title: '本地改标题'),
      ]);
      await local.saveSyncBase(_item('i', updatedAt: t, title: '基准标题'));
      remote.remoteItems.add(_item('i', updatedAt: t, title: '基准标题'));
      remote.failUpsert = true;
      final repo = ItemRepository(local: local, remote: remote);

      final items = await repo.fetchAll();

      // Local newer edit survives the pull even though the re-push fails.
      expect(items.first.title, '本地改标题');
      expect(remote.upserted, isEmpty);
      // The failed push leaves the old base snapshot in place instead of
      // advancing it, so the next pull merges against the retained base.
      final base = await local.loadSyncBase('i');
      expect(base?.title, '基准标题');
    });
  });
}
