import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pickclip/core/utils/clip_format.dart';
import 'package:pickclip/data/local/local_store.dart';
import 'package:pickclip/data/models/clip_item.dart';
import 'package:pickclip/data/models/highlight.dart';
import 'package:pickclip/data/models/item_revision.dart';
import 'package:pickclip/data/repositories/item_repository.dart';
import 'package:pickclip/features/detail/highlight_selection.dart';
import 'package:pickclip/features/detail/item_detail_page.dart';
import 'package:pickclip/features/detail/reader_layout.dart';
import 'package:pickclip/features/detail/reader_meta.dart';
import 'package:pickclip/services/reader/reader_progress_store.dart';
import 'package:pickclip/state/clip_store.dart';

/// In-memory local store for widget tests.
class _FakeLocalStore extends LocalStore {
  final Map<String, ClipItem> _rows = {};
  final List<Highlight> _highlights = [];
  final List<ItemRevision> _revisions = [];

  @override
  Future<List<ClipItem>> loadItems() async => _rows.values.toList();

  @override
  Future<void> saveHighlight(Highlight highlight) async {
    final index = _highlights.indexWhere((e) => e.id == highlight.id);
    if (index >= 0) {
      _highlights[index] = highlight;
    } else {
      _highlights.add(highlight);
    }
  }

  @override
  Future<List<Highlight>> loadHighlights(String itemId) async => _highlights
      .where((h) => h.itemId == itemId && h.deletedAt == null)
      .toList();

  @override
  Future<List<Highlight>> loadAllHighlights() async =>
      _highlights.where((h) => h.deletedAt == null).toList();

  @override
  Future<void> deleteHighlight(String id) async =>
      _highlights.removeWhere((h) => h.id == id);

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
  Future<void> saveRevision(ItemRevision revision) async {
    final index = _revisions.indexWhere((e) => e.id == revision.id);
    if (index >= 0) {
      _revisions[index] = revision;
    } else {
      _revisions.add(revision);
    }
  }

  @override
  Future<List<ItemRevision>> loadRevisions(String itemId) async =>
      _revisions.where((r) => r.itemId == itemId).toList();

  @override
  Future<void> deleteRevisions(String itemId) async =>
      _revisions.removeWhere((r) => r.itemId == itemId);

  @override
  Future<List<String>> searchFts(String query, {int limit = 50}) async => const [];
}

class _FakeReaderProgressStore implements ReaderProgressStore {
  _FakeReaderProgressStore({this.initialProgress});

  final ReaderProgress? initialProgress;
  final Map<String, double> savedFractions = {};
  final List<String> clearedIds = [];

  @override
  Future<ReaderProgress?> load(
    String itemId, {
    String? contentHash,
  }) async {
    return initialProgress;
  }

  @override
  Future<void> save(
    String itemId,
    double fraction, {
    String? contentHash,
  }) async {
    savedFractions[itemId] = fraction;
  }

  @override
  Future<void> clear(String itemId) async {
    clearedIds.add(itemId);
    savedFractions.remove(itemId);
  }
}

/// Keeps one detail State mounted while swapping the selected item id, so
/// [ItemDetailPage.didUpdateWidget] runs and per-item view state can be
/// checked across an entry switch.
class _DetailRouter extends StatefulWidget {
  const _DetailRouter({required this.store, required this.itemId});

  final ClipStore store;
  final String itemId;

  @override
  State<_DetailRouter> createState() => _DetailRouterState();
}

class _DetailRouterState extends State<_DetailRouter> {
  late String _id = widget.itemId;

  void select(String id) => setState(() => _id = id);

  @override
  Widget build(BuildContext context) {
    return ItemDetailPage(
      key: const ValueKey('detail'),
      store: widget.store,
      itemId: _id,
      embedded: true,
    );
  }
}

ClipItem _item({
  Map<String, dynamic> metadata = const {},
  String? content,
  String id = 'item-1',
  String title = '测试文章标题',
}) {
  final now = DateTime.now().toUtc();
  return ClipItem(
    id: id,
    metadata: metadata,
    userId: 'user-1',
    canonicalUrl: 'https://example.com/article',
    url: 'https://example.com/article',
    title: title,
    siteName: 'Example',
    author: '作者',
    publishedAt: DateTime(2026, 12, 20, 8, 30).toUtc(),
    clippedAt: now,
    createdAt: now,
    updatedAt: now,
    content: content ?? '这是正文内容，用于验证阅读栏渲染。',
    excerpt: '这是 AI 概要，总结了文章要点。',
    categoryPath: 'AI 工程与架构',
    tagIds: ['AI', '架构'],
    wordCount: 1200,
    readingMinutes: 3,
  );
}

void main() {
  testWidgets('embedded reader renders toolbar, summary, tags and frontmatter',
      (tester) async {
    final local = _FakeLocalStore();
    final repo = ItemRepository(local: local);
    final store = ClipStore(repository: repo);
    await repo.add(_item());
    await store.load();

    await tester.pumpWidget(
      MaterialApp(
        home: ItemDetailPage(store: store, itemId: 'item-1', embedded: true),
      ),
    );
    await tester.pumpAndSettle();

    // Reader toolbar
    expect(find.text('打开原网页'), findsOneWidget);
    expect(find.text('查看源码'), findsOneWidget);
    // Category badge + provenance meta row
    expect(find.text('分类：AI 工程与架构'), findsOneWidget);
    expect(find.text('作者：作者'), findsOneWidget);
    expect(find.text('发布于：2026-12-20 08:30'), findsOneWidget);
    expect(find.textContaining('1200 字'), findsOneWidget);
    expect(find.textContaining('约 3 分钟'), findsOneWidget);
    // Title and removable tags
    expect(find.text('测试文章标题'), findsOneWidget);
    expect(find.text('#AI'), findsOneWidget);
    expect(find.text('#架构'), findsOneWidget);
    expect(find.text('添加标签'), findsOneWidget);
    // AI summary card with edit entry
    expect(find.text('AI 自动概要'), findsOneWidget);
    expect(find.text('这是 AI 概要，总结了文章要点。'), findsOneWidget);
    expect(find.byIcon(Icons.edit_outlined), findsNWidgets(3));
    // Body and frontmatter
    expect(find.text('这是正文内容，用于验证阅读栏渲染。'), findsOneWidget);
    expect(find.textContaining('source: "https://example.com/article"'),
        findsOneWidget);
    // Existing sections preserved
    expect(find.text('集合'), findsOneWidget);
    expect(find.text('高亮'), findsOneWidget);
    expect(find.text('附件'), findsOneWidget);

    store.dispose();
  });

  testWidgets('detail shows persisted AI and vector failures and dismisses '
      'them independently', (tester) async {
    final local = _FakeLocalStore();
    final repo = ItemRepository(local: local);
    final store = ClipStore(repository: repo);
    await repo.add(_item(metadata: const {
      'enrichmentError': true,
      'enrichmentErrorDetail': 'organizer unavailable',
      'embeddingErrorDetail': 'embedder unavailable',
    }));
    await store.load();

    await tester.pumpWidget(
      MaterialApp(
        home: ItemDetailPage(store: store, itemId: 'item-1', embedded: true),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('AI 整理失败'), findsOneWidget);
    expect(find.text('organizer unavailable'), findsOneWidget);
    expect(find.text('向量嵌入失败'), findsOneWidget);
    expect(find.text('embedder unavailable'), findsOneWidget);
    expect(find.text('重试整理'), findsOneWidget);
    expect(find.text('重试向量'), findsOneWidget);

    await tester.tap(find.widgetWithText(TextButton, '忽略').first);
    await tester.pumpAndSettle();

    expect(find.text('AI 整理失败'), findsNothing);
    expect(find.text('organizer unavailable'), findsNothing);
    expect(find.text('向量嵌入失败'), findsOneWidget);

    await tester.tap(find.widgetWithText(TextButton, '忽略').first);
    await tester.pumpAndSettle();

    expect(find.text('向量嵌入失败'), findsNothing);
    expect(find.text('embedder unavailable'), findsNothing);
    store.dispose();
  });

  testWidgets('source toggle switches body to raw view', (tester) async {
    final local = _FakeLocalStore();
    final repo = ItemRepository(local: local);
    final store = ClipStore(repository: repo);
    await repo.add(_item());
    await store.load();

    await tester.pumpWidget(
      MaterialApp(
        home: ItemDetailPage(store: store, itemId: 'item-1', embedded: true),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('查看源码'), findsOneWidget);
    await tester.tap(find.text('查看源码'));
    await tester.pumpAndSettle();

    expect(find.text('返回正文'), findsOneWidget);
    expect(find.text('这是正文内容，用于验证阅读栏渲染。'), findsOneWidget);
    store.dispose();
  });

  testWidgets('reader renders multi-paragraph body as separate paragraphs',
      (tester) async {
    final local = _FakeLocalStore();
    final repo = ItemRepository(local: local);
    final store = ClipStore(repository: repo);
    final now = DateTime.now().toUtc();
    await repo.add(ClipItem(
      id: 'multi-para-1',
      userId: 'user-1',
      canonicalUrl: 'https://example.com/multi',
      url: 'https://example.com/multi',
      title: '多段落条目',
      clippedAt: now,
      createdAt: now,
      updatedAt: now,
      content: '第一段正文，介绍背景。\n\n第二段正文，展开细节。',
    ));
    await store.load();

    await tester.pumpWidget(
      MaterialApp(
        home: ItemDetailPage(store: store, itemId: 'multi-para-1', embedded: true),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('第一段正文，介绍背景。'), findsOneWidget);
    expect(find.text('第二段正文，展开细节。'), findsOneWidget);
    store.dispose();
  });

  testWidgets('copy-body button copies the flattened body and confirms',
      (tester) async {
    String? copied;
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') {
        final args = call.arguments as Map<dynamic, dynamic>;
        copied = args['text'] as String?;
      }
      return null;
    });
    addTearDown(
        () => messenger.setMockMethodCallHandler(SystemChannels.platform, null));

    final local = _FakeLocalStore();
    final repo = ItemRepository(local: local);
    final store = ClipStore(repository: repo);
    final now = DateTime.now().toUtc();
    await repo.add(ClipItem(
      id: 'copy-body-1',
      userId: 'user-1',
      canonicalUrl: 'https://example.com/body',
      url: 'https://example.com/body',
      title: '正文复制条目',
      clippedAt: now,
      createdAt: now,
      updatedAt: now,
      content: '第一段正文，介绍背景。\n\n第二段正文，展开细节。',
    ));
    await store.load();

    await tester.pumpWidget(
      MaterialApp(
        home: ItemDetailPage(
            store: store, itemId: 'copy-body-1', embedded: true),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byIcon(Icons.description_outlined), findsOneWidget);
    await tester.tap(find.byIcon(Icons.description_outlined));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('正文已复制'), findsOneWidget);
    expect(
      copied,
      '第一段正文，介绍背景。\n\n第二段正文，展开细节。',
    );
    store.dispose();
  });

  testWidgets('reader shows placeholder when the item has no body content',
      (tester) async {
    final local = _FakeLocalStore();
    final repo = ItemRepository(local: local);
    final store = ClipStore(repository: repo);
    final now = DateTime.now().toUtc();
    await repo.add(ClipItem(
      id: 'empty-1',
      userId: 'user-1',
      canonicalUrl: 'https://example.com/empty',
      url: 'https://example.com/empty',
      title: '无正文条目',
      clippedAt: now,
      createdAt: now,
      updatedAt: now,
      excerpt: '只有摘要，没有正文。',
    ));
    await store.load();

    await tester.pumpWidget(
      MaterialApp(
        home: ItemDetailPage(store: store, itemId: 'empty-1', embedded: true),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('暂无正文内容。'), findsOneWidget);
    expect(find.textContaining('阅读时长'), findsNothing);
    expect(find.byIcon(Icons.description_outlined), findsNothing);
    store.dispose();
  });

  testWidgets('title edit dialog persists the new title via updateItemMeta',
      (tester) async {
    final local = _FakeLocalStore();
    final repo = ItemRepository(local: local);
    final store = ClipStore(repository: repo);
    await repo.add(_item());
    await store.load();

    await tester.pumpWidget(
      MaterialApp(
        home: ItemDetailPage(store: store, itemId: 'item-1', embedded: true),
      ),
    );
    await tester.pumpAndSettle();

    // First edit icon belongs to the title row.
    await tester.tap(find.byIcon(Icons.edit_outlined).first);
    await tester.pumpAndSettle();

    await tester.enterText(find.byType(TextField), '更新后的标题');
    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();

    expect(find.text('更新后的标题'), findsOneWidget);
    expect(store.items.first.title, '更新后的标题');
    store.dispose();
  });

  testWidgets('excerpt edit dialog persists the new excerpt via updateItemMeta',
      (tester) async {
    final local = _FakeLocalStore();
    final repo = ItemRepository(local: local);
    final store = ClipStore(repository: repo);
    await repo.add(_item());
    await store.load();

    await tester.pumpWidget(
      MaterialApp(
        home: ItemDetailPage(store: store, itemId: 'item-1', embedded: true),
      ),
    );
    await tester.pumpAndSettle();

    // The summary card's edit entry opens the excerpt dialog.
    await tester.tap(find.byTooltip('编辑概要'));
    await tester.pumpAndSettle();

    await tester.enterText(find.byType(TextField), '手动更新后的概要备注。');
    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();

    expect(find.text('手动更新后的概要备注。'), findsOneWidget);
    expect(store.items.first.excerpt, '手动更新后的概要备注。');
    store.dispose();
  });

  group('formatClipTime', () {
    final now = DateTime(2026, 12, 24, 15, 30);

    test('today renders HH:mm', () {
      expect(
        formatClipTime(DateTime(2026, 12, 24, 9, 5), nowValue: now),
        '09:05',
      );
    });

    test('yesterday renders 昨天 HH:mm', () {
      expect(
        formatClipTime(DateTime(2026, 12, 23, 18, 20), nowValue: now),
        '昨天 18:20',
      );
    });

    test('this year renders MM-dd', () {
      expect(
        formatClipTime(DateTime(2026, 3, 10, 11, 0), nowValue: now),
        '03-10',
      );
    });

    test('earlier renders yyyy-MM-dd HH:mm', () {
      expect(
        formatClipTime(DateTime(2025, 11, 2, 8, 40), nowValue: now),
        '2025-11-02 08:40',
      );
    });
  });

  group('HighlightSelection body matching', () {
    const content = '第一段正文，需要高亮的句子，第二段结尾。';

    test('locates a verbatim quote and ignores missing quotes', () {
      final matches = HighlightSelection.locateMatches(content, const [
        (quote: '需要高亮的句子', color: 'yellow', occurrence: null),
        (quote: '不存在的句子', color: 'blue', occurrence: null),
      ]);
      expect(matches.length, 1);
      expect(matches.first.start, content.indexOf('需要高亮的句子'));
      expect(matches.first.color, 'yellow');
    });

    test('builds plain and highlighted segments in order', () {
      final matches = HighlightSelection.locateMatches(content, const [
        (quote: '需要高亮的句子', color: 'yellow', occurrence: null),
      ]);
      final segments = HighlightSelection.buildSegments(content, matches);

      expect(segments.first.match, isNull);
      expect(segments.first.text, '第一段正文，');

      final highlighted = segments.where((s) => s.match != null).toList();
      expect(highlighted.length, 1);
      expect(highlighted.single.text, '需要高亮的句子');

      final plainTail = segments.last;
      expect(plainTail.match, isNull);
      expect(plainTail.text, '，第二段结尾。');
    });

    test('missing quote leaves the body unmarked but still segments text', () {
      final matches = HighlightSelection.locateMatches(content, const [
        (quote: '不在正文中', color: 'pink', occurrence: null),
      ]);
      expect(matches, isEmpty);
      final segments = HighlightSelection.buildSegments(content, matches);
      expect(segments.length, 1);
      expect(segments.single.text, content);
      expect(segments.single.match, isNull);
    });
  });

  group('ReaderMeta provenance entries', () {
    ClipItem metaItem({
      String? author,
      String? siteName,
      String? url,
      DateTime? publishedAt,
      String? content,
      String? excerpt,
      int? wordCount,
      int? readingMinutes,
    }) {
      final now = DateTime.utc(2026, 12, 21, 10);
      return ClipItem(
        id: 'm',
        userId: 'user-1',
        canonicalUrl: url ?? 'https://example.com/m',
        url: url ?? 'https://example.com/m',
        title: '标题',
        siteName: siteName,
        author: author,
        excerpt: excerpt,
        publishedAt: publishedAt,
        clippedAt: now,
        createdAt: now,
        updatedAt: now,
        content: content,
        wordCount: wordCount,
        readingMinutes: readingMinutes,
      );
    }

    test('wordCountOf prefers stored count, else counts non-whitespace', () {
      expect(ReaderMeta.wordCountOf(metaItem(wordCount: 1200)), 1200);
      expect(ReaderMeta.wordCountOf(metaItem(content: 'abc  de f')), 6);
      expect(ReaderMeta.wordCountOf(metaItem()), 0);
    });

    test('readingMinutesOf prefers stored minutes, estimates and clamps minimum',
        () {
      expect(ReaderMeta.readingMinutesOf(metaItem(readingMinutes: 3)), 3);
      expect(ReaderMeta.readingMinutesOf(metaItem(content: 'a' * 500)), 2);
      expect(ReaderMeta.readingMinutesOf(metaItem()), 0);
    });

    test('hasBodyContent reports trimmed body presence', () {
      expect(ReaderMeta.hasBodyContent(metaItem(content: '正文')), isTrue);
      expect(ReaderMeta.hasBodyContent(metaItem(content: '   ')), isFalse);
      expect(ReaderMeta.hasBodyContent(metaItem()), isFalse);
    });

    test('sourceLabel prefers site name, falls back to host, blank when absent',
        () {
      expect(ReaderMeta.sourceLabel(metaItem(siteName: '掘金', url: 'https://juejin.cn/a')),
          '掘金');
      expect(ReaderMeta.sourceLabel(metaItem(url: 'https://www.example.com/a')),
          'example.com');
      expect(ReaderMeta.sourceLabel(metaItem(url: 'mailto:a@example.com')), '');
    });

    test('entries place source first, omit blank author and publish date', () {
      final full = ReaderMeta.provenanceEntries(metaItem(
        siteName: '掘金',
        author: '张三',
        publishedAt: DateTime.utc(2026, 12, 20, 8, 30),
        readingMinutes: 3,
      ));
      expect(full.map((e) => e.label).toList(),
          ['来源', '作者', '发布于', '剪藏于', '字数', '阅读时长']);
      expect(full.first.value, '掘金');
      expect(full[1].value, '张三');

      final bare = ReaderMeta.provenanceEntries(metaItem());
      expect(bare.map((e) => e.label).toList(), ['来源', '剪藏于', '字数']);
      expect(bare.first.value, 'example.com');
    });

    test('excerptLines trims, drops blank lines and preserves order', () {
      expect(ReaderMeta.excerptLines('  第一条要点。\n\n  第二条要点。\n   '),
          ['第一条要点。', '第二条要点。']);
      expect(ReaderMeta.excerptLines(null), isEmpty);
      expect(ReaderMeta.excerptLines('   \n\t '), isEmpty);
      expect(ReaderMeta.excerptLines('单行摘要'), ['单行摘要']);
    });

    test('summaryExcerpt prefers excerpt, falls back to first body paragraph',
        () {
      expect(
        ReaderMeta.summaryExcerpt(metaItem(
          excerpt: '已保存的 AI 概要。',
          content: '第一段正文。\n\n第二段正文。',
        )),
        '已保存的 AI 概要。',
      );
      expect(
        ReaderMeta.summaryExcerpt(metaItem(
          content: '第一段正文。\n\n第二段正文。',
        )),
        '第一段正文。',
      );
      expect(ReaderMeta.summaryExcerpt(metaItem()), '');
      expect(
        ReaderMeta.summaryExcerpt(metaItem(content: '   ')),
        '',
      );
    });

    test('summaryExcerpt truncates a long body lead with an ellipsis', () {
      final longBody = '正' * 200;
      final summary = ReaderMeta.summaryExcerpt(
        metaItem(content: longBody),
        maxChars: 40,
      );
      expect(summary.length, 41);
      expect(summary.endsWith('…'), isTrue);
      expect(summary.startsWith('正' * 40), isTrue);
      expect(summary.substring(0, 40), '正' * 40);
    });

    test('provenance values collapse internal line breaks to one space', () {
      final entries = ReaderMeta.provenanceEntries(metaItem(
        siteName: '掘金\n前端专栏',
        author: '张\n三',
      ));
      final source = entries.firstWhere((e) => e.label == '来源');
      final author = entries.firstWhere((e) => e.label == '作者');
      expect(source.value, '掘金 前端专栏');
      expect(author.value, '张 三');
    });

    test('frontmatter includes published_at when present and omits it otherwise',
        () {
      final withDate = ReaderMeta.frontmatter(metaItem(
        author: '张三',
        publishedAt: DateTime.utc(2026, 12, 20, 8, 30),
      ));
      expect(withDate, contains('title: "标题"'));
      expect(withDate, contains('source: "https://example.com/m"'));
      expect(withDate, contains('author: "张三"'));
      expect(withDate, contains('published_at:'));
      expect(withDate, contains('clipped_at:'));

      final bare = ReaderMeta.frontmatter(metaItem());
      expect(bare, isNot(contains('published_at:')));
      expect(bare, contains('clipped_at:'));
    });

    test('frontmatter escapes double quotes in title and source', () {
      final item = metaItem(
        url: 'https://example.com/a?x="q"',
      );
      final fm = ReaderMeta.frontmatter(item);
      expect(fm, contains('source: "https://example.com/a?x=\\"q\\""'));
    });
  });

  group('ReaderScrollProgress', () {
    test('clamps valid scroll fractions and ignores non-scrollable extents',
        () {
      expect(ReaderScrollProgress.fraction(pixels: 0, maxScrollExtent: 100), 0);
      expect(
          ReaderScrollProgress.fraction(pixels: 25, maxScrollExtent: 100), 0.25);
      expect(
          ReaderScrollProgress.fraction(pixels: 200, maxScrollExtent: 100), 1);
      expect(
          ReaderScrollProgress.fraction(pixels: -10, maxScrollExtent: 100), 0);
      expect(ReaderScrollProgress.fraction(pixels: 10, maxScrollExtent: 0), 0);
      expect(
        ReaderScrollProgress.fraction(
            pixels: 10, maxScrollExtent: double.infinity),
        0,
      );
      expect(
        ReaderScrollProgress.fraction(
            pixels: double.nan, maxScrollExtent: 100),
        0,
      );
    });

    test('shows back-to-top only after the threshold is crossed', () {
      expect(ReaderScrollProgress.shouldShowBackToTop(0), isFalse);
      expect(ReaderScrollProgress.shouldShowBackToTop(0.08), isFalse);
      expect(ReaderScrollProgress.shouldShowBackToTop(0.081), isTrue);
      expect(ReaderScrollProgress.shouldShowBackToTop(1), isTrue);
    });
  });

  testWidgets('tapping an unlocated highlight shows a fallback snackbar; '
      'located highlight scrolls without throwing', (tester) async {
    final local = _FakeLocalStore();
    final repo = ItemRepository(local: local);
    final store = ClipStore(repository: repo);
    await repo.add(_item());
    await store.load();

    await local.saveHighlight(Highlight(
      id: 'hl-matched',
      userId: 'user-1',
      itemId: 'item-1',
      quote: '用于验证阅读栏渲染',
      color: 'yellow',
      createdAt: DateTime.now().toUtc(),
    ));
    await local.saveHighlight(Highlight(
      id: 'hl-missing',
      userId: 'user-1',
      itemId: 'item-1',
      quote: '这段文字不在正文里',
      color: 'blue',
      createdAt: DateTime.now().toUtc(),
    ));

    await tester.pumpWidget(
      MaterialApp(
        home: ItemDetailPage(store: store, itemId: 'item-1', embedded: true),
      ),
    );
    await tester.pumpAndSettle();

    // Quote absent from the body: fall back with a snackbar, no hard scroll.
    final missingFinder = find.text('这段文字不在正文里');
    await tester.ensureVisible(missingFinder);
    await tester.pumpAndSettle();
    await tester.tap(missingFinder, warnIfMissed: false);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('该引文未在当前正文中定位到'), findsOneWidget);

    // Quote present in the body: the scroll attempt completes without error.
    final matchedFinder = find.text('用于验证阅读栏渲染');
    await tester.ensureVisible(matchedFinder);
    await tester.pumpAndSettle();
    await tester.tap(matchedFinder, warnIfMissed: false);
    await tester.pumpAndSettle();

    store.dispose();
  });

  testWidgets('history panel formats revision time with the shared clip-time '
      'formatter instead of raw DateTime toString', (tester) async {
    final local = _FakeLocalStore();
    final repo = ItemRepository(local: local);
    final store = ClipStore(repository: repo);
    await repo.add(_item());
    await local.saveRevision(ItemRevision(
      id: 'rev-1',
      itemId: 'item-1',
      revision: 1,
      snapshot: {'title': '旧标题'},
      changedBy: 'local',
      createdAt: DateTime.utc(2025, 11, 2, 8, 40),
    ));
    await store.load();

    await tester.pumpWidget(
      MaterialApp(
        home: ItemDetailPage(store: store, itemId: 'item-1', embedded: true),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('历史版本'));
    await tester.pumpAndSettle();

    final subtitleFinder = find.byWidgetPredicate(
      (w) => w is Text && w.data != null && w.data!.contains('旧标题'),
    );
    expect(subtitleFinder, findsOneWidget);
    final text = tester.widget<Text>(subtitleFinder.first).data!;

    // Snapshot title remains visible alongside the formatted timestamp.
    expect(text, contains('旧标题'));
    expect(text, contains('2025-11-02'));
    // Shared formatter drops seconds and microseconds; raw toString leaks them.
    expect(text, isNot(contains(RegExp(r'\.\d{6}'))));
    expect(text, isNot(contains('08:40:00')));

    store.dispose();
  });

  testWidgets('cached reader renders content without a full-screen spinner '
      'and keys its scroll view for per-item offset retention', (tester) async {
    final local = _FakeLocalStore();
    final repo = ItemRepository(local: local);
    final store = ClipStore(repository: repo);
    await repo.add(_item());
    await store.load();

    await tester.pumpWidget(
      MaterialApp(
        home: ItemDetailPage(store: store, itemId: 'item-1', embedded: true),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byType(CircularProgressIndicator), findsNothing);
    expect(find.text('测试文章标题'), findsOneWidget);

    // The scroll view carries a per-item PageStorage key so the reader offset
    // persists across a pane switch or back navigation and restores on return.
    final scrollView = tester.widget<SingleChildScrollView>(
      find.byType(SingleChildScrollView),
    );
    expect(scrollView.key, isA<PageStorageKey<String>>());
    expect((scrollView.key as PageStorageKey<String>).value, 'reader-scroll-item-1');
    store.dispose();
  });

  testWidgets('reader shows back-to-top after scrolling and hides it at top',
      (tester) async {
    final local = _FakeLocalStore();
    final repo = ItemRepository(local: local);
    final store = ClipStore(repository: repo);
    final now = DateTime.now().toUtc();
    final longBody = List<String>.generate(
      80,
      (i) => '第 ${i + 1} 段：这是用于验证阅读进度与回到顶部操作的长正文内容。',
    ).join('\n\n');
    await repo.add(ClipItem(
      id: 'long-reader-1',
      userId: 'user-1',
      canonicalUrl: 'https://example.com/long',
      url: 'https://example.com/long',
      title: '长文阅读条目',
      content: longBody,
      clippedAt: now,
      createdAt: now,
      updatedAt: now,
    ));
    await store.load();

    await tester.pumpWidget(
      MaterialApp(
        home: ItemDetailPage(
          store: store,
          itemId: 'long-reader-1',
          embedded: true,
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byTooltip('回到顶部'), findsNothing);
    await tester.drag(
      find.byType(SingleChildScrollView).first,
      const Offset(0, -500),
    );
    await tester.pumpAndSettle();
    expect(find.byTooltip('回到顶部'), findsOneWidget);

    await tester.tap(find.byTooltip('回到顶部'));
    await tester.pumpAndSettle();
    expect(find.byTooltip('回到顶部'), findsNothing);
    store.dispose();
  });

  testWidgets('restores persisted reader fraction after layout',
      (tester) async {
    final local = _FakeLocalStore();
    final repo = ItemRepository(local: local);
    final store = ClipStore(repository: repo);
    final progressStore = _FakeReaderProgressStore(
      initialProgress: const ReaderProgress(fraction: 0.5),
    );
    final now = DateTime.now().toUtc();
    final longBody = List<String>.generate(
      100,
      (i) => '第 ${i + 1} 段：用于验证跨重启阅读位置恢复的长正文内容。',
    ).join('\n\n');
    await repo.add(ClipItem(
      id: 'restore-reader-1',
      userId: 'user-1',
      canonicalUrl: 'https://example.com/restore',
      url: 'https://example.com/restore',
      title: '恢复阅读位置',
      content: longBody,
      clippedAt: now,
      createdAt: now,
      updatedAt: now,
    ));
    await store.load();

    await tester.pumpWidget(
      MaterialApp(
        home: ItemDetailPage(
          store: store,
          itemId: 'restore-reader-1',
          embedded: true,
          progressStore: progressStore,
        ),
      ),
    );
    await tester.pumpAndSettle();

    final position = tester.state<ScrollableState>(
      find.byType(Scrollable).first,
    ).position;
    expect(position.maxScrollExtent, greaterThan(0));
    expect(
      position.pixels,
      closeTo(position.maxScrollExtent * 0.5, 1.0),
    );
    store.dispose();
  });

  testWidgets('persists debounced reader scroll fraction', (tester) async {
    final local = _FakeLocalStore();
    final repo = ItemRepository(local: local);
    final store = ClipStore(repository: repo);
    final progressStore = _FakeReaderProgressStore();
    final now = DateTime.now().toUtc();
    final longBody = List<String>.generate(
      100,
      (i) => '第 ${i + 1} 段：用于验证滚动进度持久化的长正文内容。',
    ).join('\n\n');
    await repo.add(ClipItem(
      id: 'save-reader-1',
      userId: 'user-1',
      canonicalUrl: 'https://example.com/save',
      url: 'https://example.com/save',
      title: '保存阅读位置',
      content: longBody,
      clippedAt: now,
      createdAt: now,
      updatedAt: now,
    ));
    await store.load();

    await tester.pumpWidget(
      MaterialApp(
        home: ItemDetailPage(
          store: store,
          itemId: 'save-reader-1',
          embedded: true,
          progressStore: progressStore,
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.drag(
      find.byType(SingleChildScrollView).first,
      const Offset(0, -700),
    );
    await tester.pumpAndSettle();
    await tester.pump(const Duration(milliseconds: 600));

    expect(progressStore.savedFractions['save-reader-1'], isNotNull);
    expect(progressStore.savedFractions['save-reader-1'], greaterThan(0));
    store.dispose();
  });

  testWidgets('source/body view toggle is isolated per item and retained per '
      'clip across switches', (tester) async {
    final local = _FakeLocalStore();
    final repo = ItemRepository(local: local);
    final store = ClipStore(repository: repo);
    final now = DateTime.now().toUtc();
    await repo.add(ClipItem(
      id: 'item-a',
      userId: 'user-1',
      canonicalUrl: 'https://example.com/a',
      url: 'https://example.com/a',
      title: '条目甲',
      content: '甲条目专属正文内容 Alpha',
      clippedAt: now,
      createdAt: now,
      updatedAt: now,
    ));
    await repo.add(ClipItem(
      id: 'item-b',
      userId: 'user-1',
      canonicalUrl: 'https://example.com/b',
      url: 'https://example.com/b',
      title: '条目乙',
      content: '乙条目专属正文内容 Beta',
      clippedAt: now,
      createdAt: now,
      updatedAt: now,
    ));
    await store.load();

    final router = _DetailRouter(store: store, itemId: 'item-a');
    await tester.pumpWidget(MaterialApp(home: router));
    await tester.pumpAndSettle();

    // Entry A starts in the body view.
    expect(find.text('查看源码'), findsOneWidget);
    expect(find.text('返回正文'), findsNothing);

    // Switch A to the source/raw view.
    await tester.tap(find.text('查看源码'));
    await tester.pumpAndSettle();
    expect(find.text('返回正文'), findsOneWidget);
    expect(find.text('查看源码'), findsNothing);
    expect(find.text('甲条目专属正文内容 Alpha'), findsOneWidget);

    // Switch to B: B defaults to the body view; A's source flag does not leak.
    tester.state<_DetailRouterState>(find.byWidget(router)).select('item-b');
    await tester.pumpAndSettle();
    expect(find.text('查看源码'), findsOneWidget);
    expect(find.text('返回正文'), findsNothing);
    expect(find.text('乙条目专属正文内容 Beta'), findsOneWidget);

    // Back to A: A retains its own source-view toggle.
    tester.state<_DetailRouterState>(find.byWidget(router)).select('item-a');
    await tester.pumpAndSettle();
    expect(find.text('返回正文'), findsOneWidget);
    expect(find.text('查看源码'), findsNothing);

    store.dispose();
  });

  testWidgets('reader wikilink opens resolved note from body and related list',
      (tester) async {
    final local = _FakeLocalStore();
    final repo = ItemRepository(local: local);
    final store = ClipStore(repository: repo);
    final now = DateTime.now().toUtc();

    ClipItem markdownNote(
      String id,
      String path,
      String title, {
      Map<String, dynamic> wikilinkMetadata = const {},
      String? content,
    }) {
      return ClipItem(
        id: id,
        userId: 'user-1',
        canonicalUrl: 'https://example.com/$id',
        url: 'https://example.com/$id',
        title: title,
        clippedAt: now,
        createdAt: now,
        updatedAt: now,
        content: content,
        metadata: {
          'sourceFormat': 'markdown-note',
          'sourcePath': path,
          ...wikilinkMetadata,
        },
      );
    }

    await repo.add(markdownNote(
      'source-note',
      'notes/source.md',
      '来源笔记',
      content: '正文中的 [[目标笔记|跳转目标]] 链接。',
      wikilinkMetadata: {
        'wikilinks': [
          {'target': '目标笔记', 'alias': '跳转目标'},
        ],
      },
    ));
    await repo.add(markdownNote('target-note', 'notes/target.md', '目标笔记'));
    await store.load();

    final opened = <String>[];
    await tester.pumpWidget(
      MaterialApp(
        home: ItemDetailPage(
          store: store,
          itemId: 'source-note',
          embedded: true,
          onOpenItem: opened.add,
        ),
      ),
    );
    await tester.pumpAndSettle();

    final inlineLink = find.textContaining('跳转目标');
    expect(inlineLink, findsOneWidget);
    expect(
      find.byKey(const ValueKey('wikilink-related-target-note')),
      findsOneWidget,
    );

    await tester.tap(inlineLink);
    await tester.pump();
    expect(opened, ['target-note']);

    await tester.tap(
      find.byKey(const ValueKey('wikilink-related-target-note')),
    );
    await tester.pump();
    expect(opened, ['target-note', 'target-note']);

    store.dispose();
  });

  testWidgets('reader wikilink ambiguity exposes each candidate',
      (tester) async {
    final local = _FakeLocalStore();
    final repo = ItemRepository(local: local);
    final store = ClipStore(repository: repo);
    final now = DateTime.now().toUtc();

    ClipItem markdownNote(
      String id,
      String path,
      String title, {
      Map<String, dynamic> wikilinkMetadata = const {},
    }) {
      return ClipItem(
        id: id,
        userId: 'user-1',
        canonicalUrl: 'https://example.com/$id',
        url: 'https://example.com/$id',
        title: title,
        clippedAt: now,
        createdAt: now,
        updatedAt: now,
        metadata: {
          'sourceFormat': 'markdown-note',
          'sourcePath': path,
          ...wikilinkMetadata,
        },
      );
    }

    await repo.add(markdownNote(
      'ambiguous-source',
      'notes/source.md',
      '来源笔记',
      wikilinkMetadata: {
        'wikilinks': [
          {'target': '共享笔记'},
        ],
      },
    ));
    await repo.add(markdownNote('candidate-a', 'a/共享笔记.md', '共享笔记 A'));
    await repo.add(markdownNote('candidate-b', 'b/共享笔记.md', '共享笔记 B'));
    await store.load();

    final opened = <String>[];
    await tester.pumpWidget(
      MaterialApp(
        home: ItemDetailPage(
          store: store,
          itemId: 'ambiguous-source',
          embedded: true,
          onOpenItem: opened.add,
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.textContaining('2 个匹配'), findsOneWidget);
    await tester.tap(
      find.byKey(const ValueKey('wikilink-candidate-candidate-b')),
    );
    await tester.pump();
    expect(opened, ['candidate-b']);

    store.dispose();
  });
}
