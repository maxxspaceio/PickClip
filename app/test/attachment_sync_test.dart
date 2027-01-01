import 'dart:io';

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
import 'package:pickclip/data/sync/attachment_paths.dart';
import 'package:pickclip/services/attachments/attachment_upload_result.dart';

class _FakeLocalStore implements LocalStore {
  final Map<String, ClipItem> _rows = {};
  final Map<String, List<ItemRevision>> _revisions = {};
  final Map<String, Highlight> _highlights = {};
  final Map<String, Attachment> _attachments = {};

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
    _attachments.removeWhere((_, a) => a.itemId == id);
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

  @override
  Future<void> saveAttachment(Attachment attachment) async =>
      _attachments[attachment.id] = attachment;

  @override
  Future<List<Attachment>> loadAttachments(String itemId) async {
    return _attachments.values
        .where((a) => a.itemId == itemId && a.deletedAt == null)
        .toList()
      ..sort(
        (a, b) => (b.createdAt ?? DateTime.now()).compareTo(
          a.createdAt ?? DateTime.now(),
        ),
      );
  }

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

  final List<Attachment> pushed = [];
  final List<Attachment> remoteAttachments = [];
  final List<String> uploadedPaths = [];
  final List<List<int>> uploadedBytes = [];
  bool failAttachments = false;
  bool failUploadBytes = false;
  bool uploadSupported = true;
  String? signedUrl = 'https://example.com/signed';
  bool failSignedUrl = false;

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
  Future<void> upsertHighlight(Highlight highlight) async {}

  @override
  Future<void> deleteHighlight(String id) async {}

  @override
  Future<List<Highlight>> fetchHighlights() async => [];

  @override
  Future<String?> uploadAttachmentBytes({
    required String storagePath,
    required List<int> bytes,
    String? mimeType,
  }) async {
    if (failAttachments || failUploadBytes) {
      throw Exception('network down');
    }
    if (!uploadSupported) return null;
    uploadedPaths.add(storagePath);
    uploadedBytes.add(bytes);
    return storagePath;
  }

  @override
  Future<String?> createAttachmentSignedUrl(
    String storagePath, {
    int expiresInSeconds = 3600,
  }) async {
    if (failSignedUrl) throw Exception('signed URL unavailable');
    return signedUrl;
  }

  @override
  Future<void> upsertAttachment(Attachment attachment) async {
    if (failAttachments) throw Exception('network down');
    pushed.add(attachment);
    remoteAttachments.removeWhere((e) => e.id == attachment.id);
    remoteAttachments.add(attachment);
  }

  @override
  Future<void> deleteAttachment(String id) async {
    if (failAttachments) throw Exception('network down');
    final idx = remoteAttachments.indexWhere((e) => e.id == id);
    if (idx >= 0) {
      remoteAttachments[idx] = remoteAttachments[idx].copyWith(
        deletedAt: DateTime.now().toUtc(),
      );
    }
  }

  @override
  Future<List<Attachment>> fetchAttachments() async {
    if (failAttachments) throw Exception('network down');
    return [...remoteAttachments];
  }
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

Attachment _att(
  String id,
  String itemId,
  String name, {
  DateTime? deletedAt,
  String? storagePath,
}) {
  final now = DateTime.now().toUtc();
  return Attachment(
    id: id,
    userId: 'user-1',
    itemId: itemId,
    kind: 'image',
    storagePath: storagePath ?? 'user-1/$itemId/$id-$name',
    fileName: name,
    mimeType: 'image/png',
    sizeBytes: 1024,
    createdAt: now,
    deletedAt: deletedAt,
  );
}

void main() {
  group('ItemRepository attachment sync', () {
    test(
      'addAttachment uploads bytes and persists locally + pushes metadata',
      () async {
        final local = _FakeLocalStore();
        final remote = _FakeRemote();
        final repo = ItemRepository(local: local, remote: remote);
        await repo.add(_item('item-1'));

        final a = await repo.addAttachment(
          itemId: 'item-1',
          fileName: '截图.png',
          bytes: [1, 2, 3],
          mimeType: 'image/png',
          sizeBytes: 3,
          userId: 'user-1',
        );

        expect(a.isUploaded, true);
        expect(a.storagePath, startsWith('user-1/item-1/'));
        expect(remote.pushed.length, 1);
        expect(remote.pushed.first.id, a.id);
        final list = await repo.listAttachments('item-1');
        expect(list.length, 1);
        expect(list.first.fileName, '截图.png');
      },
    );

    test('resolveAttachmentDownloadUri handles remote, local and failure',
        () async {
      final local = _FakeLocalStore();
      final remote = _FakeRemote();
      final repo = ItemRepository(local: local, remote: remote);
      final uploaded = _att(
        'remote-a1',
        'item-1',
        '截图.png',
        storagePath: 'user-1/item-1/remote-a1-截图.png',
      );

      expect(
        await repo.resolveAttachmentDownloadUri(uploaded),
        Uri.parse('https://example.com/signed'),
      );

      final localFile = _att(
        'local-a1',
        'item-1',
        'note.md',
        storagePath: AttachmentPaths.localFileUri('/tmp/note.md'),
      );
      expect(await repo.resolveAttachmentDownloadUri(localFile), isNull);

      final placeholder = _att(
        'placeholder-a1',
        'item-1',
        'note.md',
        storagePath: AttachmentPaths.localPath('placeholder-a1'),
      );
      expect(await repo.resolveAttachmentDownloadUri(placeholder), isNull);

      remote.failSignedUrl = true;
      expect(await repo.resolveAttachmentDownloadUri(uploaded), isNull);
    });

    test('removes the copied local file after its bytes upload successfully',
        () async {
      final tempDir = await Directory.systemTemp.createTemp(
        'pickclip-attachment-upload',
      );
      addTearDown(() {
        if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
      });
      final copiedFile = File('${tempDir.path}/imported.png')
        ..writeAsBytesSync([1, 2, 3]);

      final local = _FakeLocalStore();
      final remote = _FakeRemote();
      final repo = ItemRepository(local: local, remote: remote);
      await repo.add(_item('item-1'));

      final attachment = await repo.addAttachment(
        itemId: 'item-1',
        fileName: 'imported.png',
        bytes: [1, 2, 3],
        mimeType: 'image/png',
        userId: 'user-1',
        localFilePath: copiedFile.path,
      );

      expect(attachment.isUploaded, isTrue);
      expect(await copiedFile.exists(), isFalse);
    });

    test(
      'addAttachment keeps local-only placeholder when upload unsupported',
      () async {
        final local = _FakeLocalStore();
        final remote = _FakeRemote()..uploadSupported = false;
        final repo = ItemRepository(local: local, remote: remote);
        await repo.add(_item('item-1'));

        final a = await repo.addAttachment(
          itemId: 'item-1',
          fileName: 'doc.pdf',
          bytes: [1],
          mimeType: 'application/pdf',
          userId: 'user-1',
        );

        expect(a.isUploaded, false);
        expect(a.storagePath, startsWith('local://'));
        expect(remote.pushed, isEmpty);
        final list = await repo.listAttachments('item-1');
        expect(list.length, 1);
      },
    );

    test('syncAttachments merges remote-only attachments into local', () async {
      final local = _FakeLocalStore();
      final remote = _FakeRemote();
      remote.remoteAttachments.add(_att('remote-a1', 'item-1', '远端图.png'));
      final repo = ItemRepository(local: local, remote: remote);

      final pushed = await repo.syncAttachments();

      expect(pushed, 0);
      final list = await repo.listAttachments('item-1');
      expect(list.any((a) => a.id == 'remote-a1'), true);
      expect(list.first.fileName, '远端图.png');
    });

    test('syncAttachments removes local rows soft-deleted on remote', () async {
      final local = _FakeLocalStore();
      final remote = _FakeRemote();
      final repo = ItemRepository(local: local, remote: remote);
      await repo.add(_item('item-1'));
      final a = await repo.addAttachment(
        itemId: 'item-1',
        fileName: '本地.png',
        bytes: [1],
        userId: 'user-1',
      );
      expect((await repo.listAttachments('item-1')).length, 1);

      remote.remoteAttachments.removeWhere((e) => e.id == a.id);
      remote.remoteAttachments.add(
        _att(a.id, 'item-1', '本地.png', deletedAt: DateTime.now().toUtc()),
      );

      await repo.syncAttachments();
      expect(await repo.listAttachments('item-1'), isEmpty);
    });

    test(
      'syncAttachments backfills uploaded local-only rows and is idempotent',
      () async {
        final local = _FakeLocalStore();
        final remote = _FakeRemote();
        final repo = ItemRepository(local: local, remote: remote);
        await repo.add(_item('item-1'));
        await repo.addAttachment(
          itemId: 'item-1',
          fileName: '离线.png',
          bytes: [1],
          userId: 'user-1',
        );
        // Simulate a failed push: clear remote side.
        remote.pushed.clear();
        remote.remoteAttachments.clear();

        final first = await repo.syncAttachments();
        expect(first, 1);
        expect(remote.pushed.length, 1);

        final second = await repo.syncAttachments();
        expect(second, 0);
        expect(remote.pushed.length, 1);
      },
    );

    test('syncAttachments skips attachments of local-only items', () async {
      final local = _FakeLocalStore();
      final remote = _FakeRemote();
      final localOnly = _item('offline')
          .copyWith(metadata: const {'localOnly': true});
      await local.saveItems([localOnly]);
      await local.saveAttachment(_att('a-offline', 'offline', '本地.png'));
      final repo = ItemRepository(local: local, remote: remote);

      final pushed = await repo.syncAttachments();

      expect(pushed, 0);
      expect(remote.pushed, isEmpty);
    });

    test('syncAttachments retries readable file:// attachment bytes',
        () async {
      final tempDir = await Directory.systemTemp.createTemp(
        'pickclip-attachment-retry',
      );
      addTearDown(() {
        if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
      });
      final file = File('${tempDir.path}/imported.png')
        ..writeAsBytesSync([1, 2, 3]);

      final local = _FakeLocalStore();
      final remote = _FakeRemote();
      await local.saveItems([_item('item-1')]);
      await local.saveAttachment(
        _att(
          'local-a1',
          'item-1',
          'imported.png',
          storagePath: AttachmentPaths.localFileUri(file.path),
        ),
      );
      final repo = ItemRepository(local: local, remote: remote);

      final pushed = await repo.syncAttachments();

      expect(pushed, 1);
      expect(remote.uploadedPaths.single, startsWith('user-1/item-1/local-a1-'));
      expect(remote.uploadedBytes.single, [1, 2, 3]);
      expect(await file.exists(), isFalse);
      final saved = (await local.loadAttachments('item-1')).single;
      expect(saved.isUploaded, isTrue);
      expect(saved.storagePath, remote.uploadedPaths.single);
      expect(remote.pushed.single.id, saved.id);
    });

    test('syncAttachments keeps file:// row when local bytes are missing',
        () async {
      final tempDir = await Directory.systemTemp.createTemp(
        'pickclip-attachment-missing',
      );
      addTearDown(() {
        if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
      });
      final missing = File('${tempDir.path}/missing.png');

      final local = _FakeLocalStore();
      final remote = _FakeRemote();
      await local.saveItems([_item('item-1')]);
      await local.saveAttachment(
        _att(
          'local-missing',
          'item-1',
          'missing.png',
          storagePath: AttachmentPaths.localFileUri(missing.path),
        ),
      );
      final repo = ItemRepository(local: local, remote: remote);

      final pushed = await repo.syncAttachments();

      expect(pushed, 0);
      expect(remote.uploadedPaths, isEmpty);
      expect(remote.pushed, isEmpty);
      final saved = (await local.loadAttachments('item-1')).single;
      expect(saved.hasLocalFile, isTrue);
    });

    test('syncAttachments retains local file after upload failure', () async {
      final tempDir = await Directory.systemTemp.createTemp(
        'pickclip-attachment-upload-failure',
      );
      addTearDown(() {
        if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
      });
      final file = File('${tempDir.path}/imported.png')
        ..writeAsBytesSync([1, 2, 3]);

      final local = _FakeLocalStore();
      final remote = _FakeRemote()..failUploadBytes = true;
      await local.saveItems([_item('item-1')]);
      await local.saveAttachment(
        _att(
          'local-failed',
          'item-1',
          'imported.png',
          storagePath: AttachmentPaths.localFileUri(file.path),
        ),
      );
      final repo = ItemRepository(local: local, remote: remote);

      final pushed = await repo.syncAttachments();

      expect(pushed, 0);
      expect(await file.exists(), isTrue);
      final saved = (await local.loadAttachments('item-1')).single;
      expect(saved.hasLocalFile, isTrue);
      expect(repo.lastError, isNotNull);
    });

    test('uploadLocalAttachment reports non-file and unavailable states',
        () async {
      final local = _FakeLocalStore();
      final remote = _FakeRemote();
      final repo = ItemRepository(local: local, remote: remote);
      final uploaded = _att('remote-a1', 'item-1', '云端.png');
      final placeholder = _att(
        'placeholder-a1',
        'item-1',
        '等待.png',
        storagePath: AttachmentPaths.localPath('placeholder-a1'),
      );

      expect(
        await repo.uploadLocalAttachment(uploaded),
        isA<AttachmentUploadResult>()
            .having((r) => r.status, 'status',
                AttachmentUploadStatus.alreadyUploaded),
      );
      expect(
        await repo.uploadLocalAttachment(placeholder),
        isA<AttachmentUploadResult>()
            .having((r) => r.status, 'status',
                AttachmentUploadStatus.noLocalBytes),
      );

      final offlineRepo = ItemRepository(local: local);
      final localFile = _att(
        'local-a1',
        'item-1',
        '本地.png',
        storagePath: AttachmentPaths.localFileUri('/tmp/does-not-exist.png'),
      );
      expect(
        await offlineRepo.uploadLocalAttachment(localFile),
        isA<AttachmentUploadResult>()
            .having((r) => r.status, 'status',
                AttachmentUploadStatus.remoteUnavailable),
      );
    });

    test('syncAttachments skips local-only placeholder rows', () async {
      final local = _FakeLocalStore();
      final remote = _FakeRemote()..uploadSupported = false;
      final repo = ItemRepository(local: local, remote: remote);
      await repo.add(_item('item-1'));
      await repo.addAttachment(
        itemId: 'item-1',
        fileName: '离线.pdf',
        bytes: [1],
        userId: 'user-1',
      );

      final pushed = await repo.syncAttachments();
      expect(pushed, 0);
      expect(remote.pushed, isEmpty);
    });

    test('deleteAttachment removes local and soft-deletes remote', () async {
      final local = _FakeLocalStore();
      final remote = _FakeRemote();
      final repo = ItemRepository(local: local, remote: remote);
      await repo.add(_item('item-1'));
      final a = await repo.addAttachment(
        itemId: 'item-1',
        fileName: '图.png',
        bytes: [1],
        userId: 'user-1',
      );

      await repo.deleteAttachment(a.id);

      expect(await repo.listAttachments('item-1'), isEmpty);
      expect(remote.remoteAttachments.first.deletedAt, isNotNull);
    });

    test(
      'remote failure records lastError and returns 0 without throwing',
      () async {
        final local = _FakeLocalStore();
        final remote = _FakeRemote()..failAttachments = true;
        final repo = ItemRepository(local: local, remote: remote);
        await repo.add(_item('item-1'));
        await repo.addAttachment(
          itemId: 'item-1',
          fileName: '图.png',
          bytes: [1],
          userId: 'user-1',
        );

        final pushed = await repo.syncAttachments();
        expect(pushed, 0);
        expect(repo.lastError, isNotNull);
      },
    );

    test('no remote configured returns 0', () async {
      final local = _FakeLocalStore();
      final repo = ItemRepository(local: local);
      expect(await repo.syncAttachments(), 0);
    });
  });
}
