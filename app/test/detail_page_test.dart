import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pickclip/core/utils/clip_format.dart';
import 'package:pickclip/data/local/local_store.dart';
import 'package:pickclip/data/models/clip_item.dart';
import 'package:pickclip/data/models/item_revision.dart';
import 'package:pickclip/data/repositories/item_repository.dart';
import 'package:pickclip/features/detail/highlight_selection.dart';
import 'package:pickclip/features/detail/item_detail_page.dart';
import 'package:pickclip/state/clip_store.dart';

/// In-memory local store for widget tests.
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
  Future<List<ItemRevision>> loadRevisions(String itemId) async => [];

  @override
  Future<void> deleteRevisions(String itemId) async {}

  @override
  Future<List<String>> searchFts(String query, {int limit = 50}) async => const [];
}

ClipItem _item() {
  final now = DateTime.now().toUtc();
  return ClipItem(
    id: 'item-1',
    userId: 'user-1',
    canonicalUrl: 'https://example.com/article',
    url: 'https://example.com/article',
    title: '测试文章标题',
    siteName: 'Example',
    author: '作者',
    clippedAt: now,
    createdAt: now,
    updatedAt: now,
    content: '这是正文内容，用于验证阅读栏渲染。',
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
    // Category badge + provenance
    expect(find.text('分类：AI 工程与架构'), findsOneWidget);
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
        (quote: '需要高亮的句子', color: 'yellow'),
        (quote: '不存在的句子', color: 'blue'),
      ]);
      expect(matches.length, 1);
      expect(matches.first.start, content.indexOf('需要高亮的句子'));
      expect(matches.first.color, 'yellow');
    });

    test('builds plain and highlighted segments in order', () {
      final matches = HighlightSelection.locateMatches(content, const [
        (quote: '需要高亮的句子', color: 'yellow'),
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
        (quote: '不在正文中', color: 'pink'),
      ]);
      expect(matches, isEmpty);
      final segments = HighlightSelection.buildSegments(content, matches);
      expect(segments.length, 1);
      expect(segments.single.text, content);
      expect(segments.single.match, isNull);
    });
  });
}
