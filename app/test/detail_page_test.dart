import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pickclip/data/local/local_store.dart';
import 'package:pickclip/data/models/clip_item.dart';
import 'package:pickclip/data/models/item_revision.dart';
import 'package:pickclip/data/repositories/item_repository.dart';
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
  testWidgets('embedded reader renders Stitch toolbar, summary, tags and frontmatter',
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
    // AI summary card
    expect(find.text('AI 自动概要'), findsOneWidget);
    expect(find.text('这是 AI 概要，总结了文章要点。'), findsOneWidget);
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
}
