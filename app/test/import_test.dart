import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:pickclip/data/local/local_store.dart';
import 'package:pickclip/data/models/attachment.dart';
import 'package:pickclip/data/models/clip_item.dart';
import 'package:pickclip/data/models/item_revision.dart';
import 'package:pickclip/data/repositories/item_repository.dart';
import 'package:pickclip/services/import_export/bookmark_importer.dart';
import 'package:pickclip/services/import_export/import_attachment_store.dart';
import 'package:pickclip/state/clip_store.dart';

/// In-memory local store for unit tests.
class _FakeLocalStore extends LocalStore {
  final Map<String, ClipItem> _rows = {};
  final Map<String, List<ItemRevision>> _revisions = {};
  final Map<String, List<Attachment>> _attachments = {};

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
  Future<void> saveAttachment(Attachment attachment) async {
    final list = _attachments.putIfAbsent(attachment.itemId, () => []);
    list.removeWhere((existing) => existing.id == attachment.id);
    list.add(attachment);
  }

  @override
  Future<List<Attachment>> loadAttachments(String itemId) async =>
      List.unmodifiable(_attachments[itemId] ?? const []);

  @override
  Future<List<Attachment>> loadAllAttachments() async =>
      List.unmodifiable(_attachments.values.expand((list) => list));

  @override
  Future<void> deleteAttachment(String id) async {
    for (final list in _attachments.values) {
      list.removeWhere((attachment) => attachment.id == id);
    }
  }

  @override
  Future<List<String>> searchFts(String query, {int limit = 50}) async =>
      const [];
}

class _FlakyRepository extends ItemRepository {
  _FlakyRepository(LocalStore local) : super(local: local);

  /// Canonical URLs that fail on the first write but succeed on retry.
  final Set<String> failedOnce = {};

  @override
  Future<void> add(ClipItem item) async {
    if (item.canonicalUrl.contains('/bad/') &&
        !failedOnce.contains(item.canonicalUrl)) {
      failedOnce.add(item.canonicalUrl);
      throw StateError('local write rejected');
    }
    await super.add(item);
  }
}

/// Repository whose first matching write blocks until the test releases it, so
/// a batch cancel can be requested while one record is still running.
class _BlockingFirstRepository extends ItemRepository {
  _BlockingFirstRepository(LocalStore local) : super(local: local);

  final Completer<void> started = Completer<void>();
  final Completer<void> gate = Completer<void>();
  bool _blocked = false;

  @override
  Future<void> add(ClipItem item) async {
    if (!_blocked && item.canonicalUrl.contains('/row0')) {
      _blocked = true;
      started.complete();
      await gate.future;
    }
    await super.add(item);
  }
}

void main() {
  final importer = BookmarkImporter();

  group('BookmarkImporter CSV', () {
    test('parses header row with url/title/site columns and quoted commas', () {
      const csv = '''url,title,site
https://example.com/a,文章 A,Example
"https://example.com/b","标题, 带逗号",站点 B
https://example.com/c,文章 C,''';
      final items = importer.parse(csv, fileName: 'data.csv');
      expect(items.length, 3);
      expect(items[0].url, 'https://example.com/a');
      expect(items[0].title, '文章 A');
      expect(items[0].siteName, 'Example');
      expect(items[1].title, '标题, 带逗号');
      expect(items[1].siteName, '站点 B');
      expect(items[2].siteName, 'example.com');
    });

    test('falls back to first column url, second title without header', () {
      const csv = '''https://example.com/x,链接 X
https://example.com/y,链接 Y''';
      final items = importer.parse(csv, fileName: 'data.csv');
      expect(items.length, 2);
      expect(items[0].title, '链接 X');
      expect(items[1].canonicalUrl, 'https://example.com/y');
    });

    test('recognizes Chinese header columns', () {
      const csv = '''网址,标题,来源
https://example.com/z,中文标题,某站''';
      final items = importer.parse(csv, fileName: 'data.csv');
      expect(items.length, 1);
      expect(items[0].title, '中文标题');
      expect(items[0].siteName, '某站');
    });

    test('parse dispatches by extension', () {
      final html = importer.parse(
        '<a href="https://example.com/h">H</a>',
        fileName: 'bookmarks.html',
      );
      expect(html.single.url, 'https://example.com/h');

      final csv = importer.parse(
        'url,title\nhttps://example.com/c,C',
        fileName: 'data.csv',
      );
      expect(csv.single.title, 'C');

      final txt = importer.parse(
        'https://example.com/t\n',
        fileName: 'links.txt',
      );
      expect(txt.single.url, 'https://example.com/t');
    });
  });

  group('ClipStore.importFromText', () {
    test('adds new items and skips existing and in-batch duplicates', () async {
      final local = _FakeLocalStore();
      final repo = ItemRepository(local: local);
      final store = ClipStore(repository: repo);

      // Seed an existing item with the same canonical URL.
      final now = DateTime.now().toUtc();
      await repo.add(
        ClipItem(
          id: 'seed-1',
          userId: 'local-user',
          canonicalUrl: 'https://example.com/old',
          url: 'https://example.com/old',
          title: '已有',
          clippedAt: now,
          createdAt: now,
          updatedAt: now,
        ),
      );
      await store.load();

      const text = '''https://example.com/old,重复的旧链接
https://example.com/new1,新链接一
https://example.com/new1,批次内重复
https://example.com/new2,新链接二''';
      final result = await store.importFromText(text, fileName: 'links.txt');

      expect(result.parsed, 4);
      expect(result.added, 2);
      expect(result.skippedDuplicates, 2);
      expect(store.items.length, 3);
      expect(
        store.items.map((e) => e.canonicalUrl),
        containsAll([
          'https://example.com/old',
          'https://example.com/new1',
          'https://example.com/new2',
        ]),
      );
    });

    test('persists source column mapping and row provenance', () async {
      final local = _FakeLocalStore();
      final repo = ItemRepository(local: local);
      final store = ClipStore(repository: repo);
      await store.load();

      const csv = '''网址,标题,备注
https://example.com/mapped,映射标题,映射备注''';
      await store.importFromText(csv, fileName: 'mapping.csv');

      final item = store.items.singleWhere(
        (e) => e.canonicalUrl == 'https://example.com/mapped',
      );
      expect(item.title, '映射标题');
      expect(item.excerpt, '映射备注');
      expect(item.metadata['sourceFile'], 'mapping.csv');
      expect(item.metadata['sourceIndex'], 0);
      expect(item.metadata['sourceFields'], {
        '网址': 'url',
        '标题': 'title',
        '备注': 'excerpt',
      });
    });

    test('imports Markdown notes with body and vault path provenance', () async {
      final local = _FakeLocalStore();
      final repo = ItemRepository(local: local);
      final store = ClipStore(repository: repo);
      await store.load();

      const markdown = '''---
title: 本地笔记
url: https://example.com/markdown
tags: [笔记, 导入]
---

这是 Markdown 正文。
''';
      final result = await store.importFromText(
        markdown,
        fileName: 'note.md',
        sourcePath: '/vault/note.md',
      );

      expect(result.parsed, 1);
      expect(result.added, 1);
      final item = store.items.single;
      expect(item.title, '本地笔记');
      expect(item.content, contains('这是 Markdown 正文'));
      expect(item.tagIds, ['笔记', '导入']);
      expect(item.metadata['sourceFormat'], 'markdown-note');
      expect(item.metadata['sourceFile'], 'note.md');
      expect(item.metadata['sourcePath'], '/vault/note.md');
      expect(item.metadata['sourceIndex'], 0);
    });

    test('resolves wikilinks after the linked note is imported later',
        () async {
      final local = _FakeLocalStore();
      final repo = ItemRepository(local: local);
      final store = ClipStore(repository: repo);
      await store.load();

      const sourceMarkdown = '''# Source

See [[Target Note]] and [[Missing Note]].
''';
      await store.importFromText(
        sourceMarkdown,
        fileName: 'source.md',
        sourcePath: '/vault/source.md',
      );

      ClipItem source = store.items.singleWhere(
        (item) => item.metadata['sourcePath'] == '/vault/source.md',
      );
      var links = source.metadata['wikilinks'] as List;
      expect(links[0]['resolutionStatus'], 'unresolved');
      expect(links[1]['resolutionStatus'], 'unresolved');

      const targetMarkdown = '''# Target Note

Linked body.
''';
      await store.importFromText(
        targetMarkdown,
        fileName: 'target.md',
        sourcePath: '/vault/target.md',
      );

      final target = store.items.singleWhere(
        (item) => item.metadata['sourcePath'] == '/vault/target.md',
      );
      source = store.items.singleWhere(
        (item) => item.metadata['sourcePath'] == '/vault/source.md',
      );
      links = source.metadata['wikilinks'] as List;

      expect(links[0]['resolutionStatus'], 'resolved');
      expect(links[0]['resolvedItemId'], target.id);
      expect(links[0]['resolvedSourcePath'], '/vault/target.md');
      expect(links[1]['resolutionStatus'], 'unresolved');
    });

    test('copies existing Markdown attachments into local attachment storage',
        () async {
      final vault = await Directory.systemTemp.createTemp('pickclip-md-vault');
      final attachmentRoot =
          await Directory.systemTemp.createTemp('pickclip-attachments');
      addTearDown(() {
        if (vault.existsSync()) vault.deleteSync(recursive: true);
        if (attachmentRoot.existsSync()) {
          attachmentRoot.deleteSync(recursive: true);
        }
      });

      final imageBytes = [0x89, 0x50, 0x4e, 0x47, 1, 2, 3];
      File('${vault.path}/image.png').writeAsBytesSync(imageBytes);
      final note = File('${vault.path}/note.md')
        ..writeAsStringSync('![图表](image.png)\n\n笔记正文。');

      final local = _FakeLocalStore();
      final repo = ItemRepository(local: local);
      final store = ClipStore(
        repository: repo,
        attachmentStore: ImportAttachmentStore(rootDirectory: attachmentRoot),
      );
      await store.load();

      final result = await store.importFromFile(note.path);

      expect(result.added, 1);
      final item = store.items.single;
      final attachments = await repo.listAttachments(item.id);
      expect(attachments, hasLength(1));

      final attachment = attachments.single;
      expect(attachment.fileName, 'image.png');
      expect(attachment.mimeType, 'image/png');
      expect(attachment.sizeBytes, imageBytes.length);
      expect(attachment.hasLocalFile, isTrue);
      expect(attachment.isUploaded, isFalse);
      expect(attachment.localFilePath, isNotNull);

      final copied = File(attachment.localFilePath!);
      expect(await copied.exists(), isTrue);
      expect(await copied.readAsBytes(), imageBytes);

      await store.deleteAttachment(attachment.id);
      expect(await copied.exists(), isFalse);
      expect(await repo.listAttachments(item.id), isEmpty);
    });

    test('keeps Markdown import successful when an attachment file is missing',
        () async {
      final vault = await Directory.systemTemp.createTemp('pickclip-md-missing');
      final attachmentRoot =
          await Directory.systemTemp.createTemp('pickclip-attachments-missing');
      addTearDown(() {
        if (vault.existsSync()) vault.deleteSync(recursive: true);
        if (attachmentRoot.existsSync()) {
          attachmentRoot.deleteSync(recursive: true);
        }
      });

      final note = File('${vault.path}/note.md')
        ..writeAsStringSync('![缺失](missing.png)\n\n笔记正文。');

      final local = _FakeLocalStore();
      final repo = ItemRepository(local: local);
      final store = ClipStore(
        repository: repo,
        attachmentStore: ImportAttachmentStore(rootDirectory: attachmentRoot),
      );
      await store.load();

      final result = await store.importFromFile(note.path);

      expect(result.added, 1);
      expect(await repo.listAttachments(store.items.single.id), isEmpty);
      expect(
        store.items.single.metadata['attachmentReferences'],
        hasLength(1),
      );
    });
  });

  group('ClipStore.importFromFiles', () {
    late Directory tmp;

    setUp(() {
      tmp = Directory.systemTemp.createTempSync('pickclip_batch_');
    });

    tearDown(() {
      if (tmp.existsSync()) tmp.deleteSync(recursive: true);
    });

    Future<ClipStore> buildStore() async {
      final local = _FakeLocalStore();
      final repo = ItemRepository(local: local);
      final store = ClipStore(repository: repo);
      await store.load();
      return store;
    }

    String writeFile(String name, String content) {
      final f = File('${tmp.path}/$name');
      f.writeAsStringSync(content);
      return f.path;
    }

    test(
      'imports multiple files, aggregates totals and per-file results',
      () async {
        final store = await buildStore();
        final csv = writeFile(
          'a.csv',
          'url,title\nhttps://example.com/a,甲\nhttps://example.com/b,乙',
        );
        final txt = writeFile(
          'b.txt',
          'https://example.com/c,丙\nhttps://example.com/d,丁\n',
        );
        final progress = <String>[];
        final result = await store.importFromFiles(
          [csv, txt],
          onProgress: (done, total, current) =>
              progress.add('$done/$total:$current'),
        );

        expect(result.totalParsed, 4);
        expect(result.totalAdded, 4);
        expect(result.totalSkipped, 0);
        expect(result.failedFiles, 0);
        expect(result.cancelled, false);
        expect(result.files.length, 2);
        expect(result.files[0].fileName, 'a.csv');
        expect(result.files[0].added, 2);
        expect(result.files[1].added, 2);
        expect(store.items.length, 4);
        expect(progress.first, startsWith('0/2'));
        expect(progress.last, '2/2:');
      },
    );

    test('recursively imports supported files from a selected folder',
        () async {
      final store = await buildStore();
      final vault = Directory('${tmp.path}/vault')..createSync();
      File('${vault.path}/a.md').writeAsStringSync('''
---
title: 文件夹笔记 A
url: https://example.com/folder-a
---

正文 A
''');
      final subdirectory = Directory('${vault.path}/sub')..createSync();
      File('${subdirectory.path}/b.markdown').writeAsStringSync('''
---
title: 文件夹笔记 B
url: https://example.com/folder-b
---

正文 B
''');
      File('${vault.path}/image.png').writeAsBytesSync([1, 2, 3]);

      final result = await store.importFromFiles([vault.path]);

      expect(result.totalParsed, 2);
      expect(result.totalAdded, 2);
      expect(result.failedFiles, 0);
      expect(store.items, hasLength(2));
      expect(
        store.items.every(
          (item) =>
              (item.metadata['sourcePath'] as String?)?.contains('/vault/') ==
              true,
        ),
        isTrue,
      );
    });

    test('deduplicates same URL across files and within batch', () async {
      final store = await buildStore();
      final a = writeFile(
        'a.csv',
        'url,title\nhttps://example.com/x,同链接\nhttps://example.com/y,乙',
      );
      final b = writeFile(
        'b.txt',
        'https://example.com/x,重复\nhttps://example.com/z,丙\n',
      );

      final result = await store.importFromFiles([a, b]);

      expect(result.totalParsed, 4);
      expect(result.totalAdded, 3);
      expect(result.totalSkipped, 1);
      expect(
        store.items.map((e) => e.canonicalUrl),
        containsAll([
          'https://example.com/x',
          'https://example.com/y',
          'https://example.com/z',
        ]),
      );
    });

    test('failed file is isolated and remaining files still import', () async {
      final store = await buildStore();
      final good = writeFile('good.txt', 'https://example.com/g,好');
      final missing = '${tmp.path}/does-not-exist.csv';

      final result = await store.importFromFiles([missing, good]);

      expect(result.failedFiles, 1);
      expect(result.files[0].ok, false);
      expect(result.files[0].error, isNotNull);
      expect(result.files[1].added, 1);
      expect(result.totalAdded, 1);
    });

    test('cancellation between files stops later files', () async {
      final store = await buildStore();
      final a = writeFile('a.txt', 'https://example.com/a,甲');
      final b = writeFile('b.txt', 'https://example.com/b,乙');
      var cancel = false;

      final result = await store.importFromFiles(
        [a, b],
        onProgress: (done, total, _) {
          // Request cancel once the first file has been processed, right as
          // the second file is about to start.
          if (done == 1) cancel = true;
        },
        shouldCancel: () => cancel,
      );

      expect(result.cancelled, true);
      expect(result.files.length, 1);
      expect(result.totalAdded, 1);
    });

    test('cancellation stops remaining rows within one large file', () async {
      final local = _FakeLocalStore();
      final repo = _BlockingFirstRepository(local);
      final store = ClipStore(repository: repo);
      await store.load();

      final rows = List.generate(
        6,
        (i) => 'https://example.com/row$i,标题$i',
      ).join('\n');
      final file = writeFile('big.txt', rows);

      var cancel = false;
      final future = store.importFromFiles([file], shouldCancel: () => cancel);

      // Wait until the first record's write is in flight, then request cancel.
      await repo.started.future;
      cancel = true;
      repo.gate.complete();

      final result = await future;

      expect(result.cancelled, isTrue);
      expect(result.totalParsed, 6);
      // Only the write that was already running completed; rows 1..5 were
      // cancelled before reaching the repository.
      expect(result.totalAdded, 1);
      expect(store.items.length, 1);
      expect(store.items.single.canonicalUrl, 'https://example.com/row0');
      expect(store.importPendingCount, 0);
    });
  });

  group('ClipStore import queue failure retention and retry', () {
    test('a failing record is retained per item and retries without dropping '
        'the successful record', () async {
      final local = _FakeLocalStore();
      final repo = _FlakyRepository(local);
      final store = ClipStore(repository: repo);
      await store.load();

      const text = '''https://example.com/bad/one,失败行
https://example.com/good/one,成功行''';
      final result = await store.importFromText(text, fileName: 'links.txt');

      expect(result.parsed, 2);
      expect(result.added, 1);
      expect(result.failedItems, 1);
      expect(store.items.length, 1);
      expect(store.importFailedCount, 1);
      expect(store.importFailedEntries.single.sourceFile, 'links.txt');
      expect(
        store.importFailureMessage(store.importFailedEntries.single.id),
        contains('local write rejected'),
      );

      await store.retryImportFailed();

      expect(store.items.length, 2);
      expect(store.importFailedCount, 0);
    });

    test('re-importing a retained failure counts the retry result and '
        'reloads the library on success', () async {
      final local = _FakeLocalStore();
      final repo = _FlakyRepository(local);
      final store = ClipStore(repository: repo);
      await store.load();

      const text = '''https://example.com/bad/one,失败行
https://example.com/good/one,成功行''';
      final first = await store.importFromText(text, fileName: 'links.txt');
      expect(first.added, 1);
      expect(first.failedItems, 1);
      expect(store.items.length, 1);

      // The same row is imported again (e.g. user re-picks the file) while the
      // failed entry is still retained in the queue. The repository write now
      // succeeds; the retry must be counted and the in-memory list refreshed.
      final second = await store.importFromText(text, fileName: 'links.txt');

      expect(second.parsed, 2);
      expect(second.added, 1);
      expect(second.skippedDuplicates, 1);
      expect(second.failedItems, 0);
      expect(store.items.length, 2);
      expect(store.importFailedCount, 0);
      expect(store.items.any((e) => e.canonicalUrl.contains('/bad/')), isTrue);
    });
  });
}
