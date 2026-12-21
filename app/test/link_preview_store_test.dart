import 'package:flutter_test/flutter_test.dart';
import 'package:pickclip/data/local/local_store.dart';
import 'package:pickclip/data/models/clip_item.dart';
import 'package:pickclip/data/models/item_revision.dart';
import 'package:pickclip/data/repositories/item_repository.dart';
import 'package:pickclip/services/link_preview/link_fetcher.dart';
import 'package:pickclip/state/clip_store.dart';

class _FakeLocalStore extends LocalStore {
  final Map<String, ClipItem> _rows = {};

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
  Future<void> delete(String id) async => _rows.remove(id);

  @override
  Future<void> saveRevision(ItemRevision revision) async {}

  @override
  Future<List<ItemRevision>> loadRevisions(String itemId) async => const [];

  @override
  Future<void> deleteRevisions(String itemId) async {}

  @override
  Future<List<String>> searchFts(String query, {int limit = 50}) async => const [];
}

class _StubFetcher implements LinkFetcher {
  _StubFetcher(this.page);

  FetchedPage? page;

  @override
  Future<FetchedPage?> fetch(String url) async => page;
}

const _html = '''
<html>
<head>
<title>标题</title>
<meta property="og:site_name" content="测试站点">
<meta property="article:author" content="李四">
</head>
<body><article><p>一段足够长的正文内容用于验证 store 层能完成 HTML 解析。</p></article></body>
</html>
''';

void main() {
  ClipStore buildStore(_StubFetcher fetcher) => ClipStore(
        repository: ItemRepository(local: _FakeLocalStore()),
        fetcher: fetcher,
      );

  test('previewLink parses fetched HTML into metadata', () async {
    final store = buildStore(_StubFetcher(
      const FetchedPage(finalUrl: 'https://example.com/a/1', html: _html),
    ));

    final meta = await store.previewLink('example.com/a/1');
    expect(meta, isNotNull);
    expect(meta!.title, '标题');
    expect(meta.siteName, '测试站点');
    expect(meta.author, '李四');
    expect(meta.hasContent, isTrue);
  });

  test('previewLink returns null for invalid URL', () async {
    final store = buildStore(_StubFetcher(
      const FetchedPage(finalUrl: 'https://example.com', html: _html),
    ));
    expect(await store.previewLink('mailto:a@example.com'), isNull);
  });

  test('previewLink returns null when fetcher cannot fetch the page', () async {
    final store = buildStore(_StubFetcher(null));
    expect(await store.previewLink('https://example.com'), isNull);
  });
}
