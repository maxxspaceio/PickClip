import 'package:flutter_test/flutter_test.dart';
import 'package:pickclip/data/local/local_store.dart';
import 'package:pickclip/data/models/clip_item.dart';
import 'package:pickclip/data/models/item_revision.dart';
import 'package:pickclip/data/repositories/item_repository.dart';
import 'package:pickclip/services/link_preview/link_fetcher.dart';
import 'package:pickclip/services/link_preview/preview_outcome.dart';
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

  const metadataOnlyHtml = '''
  <html>
  <head>
  <title>仅可读取标题的页面</title>
  <meta property="og:site_name" content="登录墙站点">
  </head>
  <body></body>
  </html>
  ''';

  test('previewLinkOutcome classifies an invalid URL', () async {
    final store = buildStore(_StubFetcher(
      const FetchedPage(finalUrl: 'https://example.com', html: _html),
    ));
    final outcome = await store.previewLinkOutcome('mailto:a@example.com');
    expect(outcome.failed, isTrue);
    expect(outcome.metadata, isNull);
    expect(outcome.reason, PreviewFailureReason.invalidUrl);
  });

  test('previewLinkOutcome classifies a missing fetcher as unreachable', () async {
    final store = ClipStore(repository: ItemRepository(local: _FakeLocalStore()));
    final outcome = await store.previewLinkOutcome('https://example.com');
    expect(outcome.failed, isTrue);
    expect(outcome.reason, PreviewFailureReason.unreachable);
  });

  test('previewLinkOutcome classifies a null fetched page as unreachable', () async {
    final store = buildStore(_StubFetcher(null));
    final outcome = await store.previewLinkOutcome('https://example.com');
    expect(outcome.failed, isTrue);
    expect(outcome.reason, PreviewFailureReason.unreachable);
  });

  test('previewLinkOutcome classifies an empty decoded body', () async {
    final store = buildStore(_StubFetcher(
      const FetchedPage(finalUrl: 'https://example.com', html: '   '),
    ));
    final outcome = await store.previewLinkOutcome('https://example.com');
    expect(outcome.failed, isTrue);
    expect(outcome.reason, PreviewFailureReason.emptyBody);
  });

  test('previewLinkOutcome retains metadata on a body-less login-walled page',
      () async {
    final store = buildStore(_StubFetcher(
      const FetchedPage(finalUrl: 'https://example.com/post/1', html: metadataOnlyHtml),
    ));
    final outcome = await store.previewLinkOutcome('https://example.com/post/1');
    expect(outcome.hasMetadata, isTrue);
    expect(outcome.failed, isFalse);
    expect(outcome.hasBody, isFalse);
    expect(outcome.reason, PreviewFailureReason.metadataOnly);
    expect(outcome.metadata!.title, '仅可读取标题的页面');
    expect(outcome.metadata!.siteName, '登录墙站点');
  });

  test('previewLinkOutcome reports a clean success with body text', () async {
    final store = buildStore(_StubFetcher(
      const FetchedPage(finalUrl: 'https://example.com/a/1', html: _html),
    ));
    final outcome = await store.previewLinkOutcome('example.com/a/1');
    expect(outcome.failed, isFalse);
    expect(outcome.reason, isNull);
    expect(outcome.hasBody, isTrue);
    expect(outcome.metadata, isNotNull);
  });
}
