import 'package:flutter_test/flutter_test.dart';
import 'package:pickclip/data/local/local_store.dart';
import 'package:pickclip/data/models/attachment.dart';
import 'package:pickclip/data/models/clip_item.dart';
import 'package:pickclip/data/models/highlight.dart';
import 'package:pickclip/data/models/item_revision.dart';
import 'package:pickclip/data/remote/remote_item_store.dart';
import 'package:pickclip/data/remote/supabase_items_api.dart'
    show SemanticMatch;
import 'package:pickclip/data/repositories/item_repository.dart';

class _FakeLocalStore implements LocalStore {
  final Map<String, ClipItem> _rows = {};
  final Map<String, List<ItemRevision>> _revisions = {};
  final Map<String, Highlight> _highlights = {};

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
    _highlights.removeWhere((_, h) => h.itemId == id);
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
  Future<List<ClipItem>> loadItemSummaries() => loadItems();

  @override
  Future<ClipItem?> getItemById(String id) async {
    final rows = await loadItems();
    for (final e in rows) {
      if (e.id == id && !e.isDeleted) return e;
    }
    return null;
  }

  @override
  Future<Map<String, ClipItem>> loadSyncBases(Iterable<String> itemIds) async {
    final result = <String, ClipItem>{};
    for (final id in itemIds) {
      final base = await loadSyncBase(id);
      if (base != null) result[id] = base;
    }
    return result;
  }

  @override
  Future<void> saveSyncBases(List<ClipItem> items) async {
    for (final item in items) {
      await saveSyncBase(item);
    }
  }

  @override
  Future<List<ClipItem>> loadItemsChangedSince(int sinceMs) => loadItems();

  @override
  Future<int> latestUpdatedAtMs() async {
    var latest = 0;
    for (final e in await loadItems()) {
      final ms = e.updatedAt.millisecondsSinceEpoch;
      if (ms > latest) latest = ms;
    }
    return latest;
  }

  @override
  Future<List<String>> searchFts(String query, {int limit = 50}) async =>
      const [];

  @override
  Future<void> saveHighlight(Highlight highlight) async =>
      _highlights[highlight.id] = highlight;

  @override
  Future<List<Highlight>> loadHighlights(String itemId) async {
    return _highlights.values
        .where((h) => h.itemId == itemId && h.deletedAt == null)
        .toList()
      ..sort(
        (a, b) => (b.createdAt ?? DateTime.now()).compareTo(
          a.createdAt ?? DateTime.now(),
        ),
      );
  }

  @override
  Future<List<Highlight>> loadAllHighlights() async =>
      _highlights.values.where((h) => h.deletedAt == null).toList();

  @override
  Future<void> deleteHighlight(String id) async => _highlights.remove(id);

  final Map<String, Attachment> _attachments = {};

  @override
  Future<void> saveAttachment(Attachment attachment) async =>
      _attachments[attachment.id] = attachment;

  @override
  Future<List<Attachment>> loadAttachments(String itemId) async => _attachments
      .values
      .where((a) => a.itemId == itemId && a.deletedAt == null)
      .toList();

  @override
  Future<List<Attachment>> loadAllAttachments() async =>
      _attachments.values.where((a) => a.deletedAt == null).toList();

  @override
  Future<void> deleteAttachment(String id) async => _attachments.remove(id);

  @override
  Future<ClipItem?> loadSyncBase(String itemId) async => null;

  @override
  Future<void> saveSyncBase(ClipItem item) async {}

  @override
  Future<void> deleteSyncBase(String itemId) async {}

  @override
  Future<int?> readSyncMeta(String key) async => null;

  @override
  Future<void> writeSyncMeta(String key, int value) async {}
}

class _FakeRemote implements RemoteItemStore {
  @override
  String? get currentUserId => null;

  final List<Highlight> pushed = [];
  final List<Highlight> remoteHighlights = [];
  bool failHighlights = false;

  @override
  Future<List<ClipItem>> fetchItems({int? sinceMs}) async => [];

  @override
  Future<List<ClipItem>> fetchDeletedItems({int? sinceMs}) async => [];

  @override
  Future<List<ClipItem>> fetchItemSummaries({int? sinceMs}) async => [];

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

  @override
  Future<void> upsertHighlight(Highlight highlight) async {
    if (failHighlights) throw Exception('network down');
    pushed.add(highlight);
    remoteHighlights.removeWhere((e) => e.id == highlight.id);
    remoteHighlights.add(highlight);
  }

  @override
  Future<void> deleteHighlight(String id) async {
    if (failHighlights) throw Exception('network down');
    final idx = remoteHighlights.indexWhere((e) => e.id == id);
    if (idx >= 0) {
      remoteHighlights[idx] = remoteHighlights[idx].copyWith(
        deletedAt: DateTime.now().toUtc(),
      );
    }
  }

  @override
  Future<List<Highlight>> fetchHighlights() async {
    if (failHighlights) throw Exception('network down');
    return [...remoteHighlights];
  }

  @override
  Future<void> upsertAttachment(Attachment attachment) async {}

  @override
  Future<void> deleteAttachment(String id) async {}

  @override
  Future<List<Attachment>> fetchAttachments() async => [];

  @override
  Future<String?> uploadAttachmentBytes({
    required String storagePath,
    required List<int> bytes,
    String? mimeType,
  }) async => storagePath;

  @override
  Future<String?> createAttachmentSignedUrl(
    String storagePath, {
    int expiresInSeconds = 3600,
  }) async => null;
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

Highlight _hl(String id, String itemId, String quote, {DateTime? deletedAt}) {
  final now = DateTime.now().toUtc();
  return Highlight(
    id: id,
    userId: 'user-1',
    itemId: itemId,
    quote: quote,
    createdAt: now,
    updatedAt: now,
    deletedAt: deletedAt,
  );
}

void main() {
  group('ItemRepository highlight sync', () {
    test('addHighlight persists locally and pushes to remote', () async {
      final local = _FakeLocalStore();
      final remote = _FakeRemote();
      final repo = ItemRepository(local: local, remote: remote);
      await repo.add(_item('item-1'));

      final h = await repo.addHighlight(itemId: 'item-1', quote: '重点句子');

      expect(remote.pushed.length, 1);
      expect(remote.pushed.first.id, h.id);
      expect(remote.pushed.first.quote, '重点句子');
      final localList = await repo.listHighlights('item-1');
      expect(localList.length, 1);
      expect(localList.first.quote, '重点句子');
    });

    test('syncHighlights merges remote-only highlights into local', () async {
      final local = _FakeLocalStore();
      final remote = _FakeRemote();
      remote.remoteHighlights.add(_hl('remote-h1', 'item-1', '远端引文'));
      final repo = ItemRepository(local: local, remote: remote);

      final pushed = await repo.syncHighlights();

      expect(pushed, 0);
      final list = await repo.listHighlights('item-1');
      expect(list.any((h) => h.id == 'remote-h1'), true);
      expect(list.first.quote, '远端引文');
    });

    test('syncHighlights removes local rows soft-deleted on remote', () async {
      final local = _FakeLocalStore();
      final remote = _FakeRemote();
      final repo = ItemRepository(local: local, remote: remote);
      await repo.add(_item('item-1'));
      final h = await repo.addHighlight(itemId: 'item-1', quote: '本地引文');
      expect((await repo.listHighlights('item-1')).length, 1);

      // Remote marks the same highlight deleted (replace the active row).
      remote.remoteHighlights.removeWhere((e) => e.id == h.id);
      remote.remoteHighlights.add(
        _hl(h.id, 'item-1', '本地引文', deletedAt: DateTime.now().toUtc()),
      );

      await repo.syncHighlights();
      expect(await repo.listHighlights('item-1'), isEmpty);
    });

    test(
      'syncHighlights backfills local-only rows and is idempotent',
      () async {
        final local = _FakeLocalStore();
        final remote = _FakeRemote();
        final repo = ItemRepository(local: local, remote: remote);
        await repo.add(_item('item-1'));
        await repo.addHighlight(itemId: 'item-1', quote: '离线高亮');
        // Simulate a failed push: clear remote side.
        remote.pushed.clear();
        remote.remoteHighlights.clear();

        final first = await repo.syncHighlights();
        expect(first, 1);
        expect(remote.pushed.length, 1);

        final second = await repo.syncHighlights();
        expect(second, 0);
        expect(remote.pushed.length, 1);
      },
    );

    test('syncHighlights skips highlights of local-only items', () async {
      final local = _FakeLocalStore();
      final remote = _FakeRemote();
      final localOnly = _item('offline')
          .copyWith(metadata: const {'localOnly': true});
      await local.saveItems([localOnly]);
      await local.saveHighlight(_hl('h-offline', 'offline', '本地引文'));
      final repo = ItemRepository(local: local, remote: remote);

      final pushed = await repo.syncHighlights();

      expect(pushed, 0);
      expect(remote.pushed, isEmpty);
    });

    test('deleteHighlight removes local and soft-deletes remote', () async {
      final local = _FakeLocalStore();
      final remote = _FakeRemote();
      final repo = ItemRepository(local: local, remote: remote);
      await repo.add(_item('item-1'));
      final h = await repo.addHighlight(itemId: 'item-1', quote: '引文');

      await repo.deleteHighlight(h.id);

      expect(await repo.listHighlights('item-1'), isEmpty);
      expect(remote.remoteHighlights.first.deletedAt, isNotNull);
    });

    test(
      'remote failure records lastError and returns 0 without throwing',
      () async {
        final local = _FakeLocalStore();
        final remote = _FakeRemote()..failHighlights = true;
        final repo = ItemRepository(local: local, remote: remote);
        await repo.add(_item('item-1'));
        await repo.addHighlight(itemId: 'item-1', quote: '引文');

        final pushed = await repo.syncHighlights();
        expect(pushed, 0);
        expect(repo.lastError, isNotNull);
      },
    );

    test('no remote configured returns 0', () async {
      final local = _FakeLocalStore();
      final repo = ItemRepository(local: local);
      expect(await repo.syncHighlights(), 0);
    });
  });
}
