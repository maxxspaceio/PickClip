import 'package:flutter_test/flutter_test.dart';
import 'package:weaveclip/data/local/local_store.dart';
import 'package:weaveclip/data/models/clip_item.dart';
import 'package:weaveclip/data/models/item_revision.dart';
import 'package:weaveclip/data/remote/remote_item_store.dart';
import 'package:weaveclip/data/remote/supabase_items_api.dart' show SemanticMatch;
import 'package:weaveclip/data/repositories/item_repository.dart';
import 'package:weaveclip/data/sync/item_conflict_merger.dart';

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

class _FakeRemote implements RemoteItemStore {
  final List<ClipItem> remoteItems = [];
  final List<ClipItem> upserted = [];

  @override
  Future<List<ClipItem>> fetchItems() async => [...remoteItems];

  @override
  Future<void> upsertItem(ClipItem item) async => upserted.add(item);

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
  });
}
