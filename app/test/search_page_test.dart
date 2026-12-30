import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pickclip/data/local/local_store.dart';
import 'package:pickclip/data/models/clip_item.dart';
import 'package:pickclip/data/models/item_revision.dart';
import 'package:pickclip/data/repositories/item_repository.dart';
import 'package:pickclip/features/search/search_page.dart';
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
  Future<List<ItemRevision>> loadRevisions(String itemId) async => [];

  @override
  Future<void> deleteRevisions(String itemId) async {}

  @override
  Future<List<String>> searchFts(String query, {int limit = 50}) async =>
      const [];
}

ClipItem _item(
  String id, {
  String? title,
  String? categoryPath,
  String? excerpt,
  String? siteName,
  List<String> tags = const [],
}) {
  final now = DateTime.utc(2026, 12, 21, 10);
  return ClipItem(
    id: id,
    userId: 'user-1',
    canonicalUrl: 'https://example.com/$id',
    url: 'https://example.com/$id',
    title: title ?? '剪藏 $id',
    excerpt: excerpt,
    categoryPath: categoryPath,
    siteName: siteName,
    tagIds: tags,
    clippedAt: now,
    createdAt: now,
    updatedAt: now,
  );
}

Future<ClipStore> _makeStore(List<ClipItem> items) async {
  final local = _FakeLocalStore();
  final repo = ItemRepository(local: local);
  for (final item in items) {
    await repo.add(item);
  }
  return ClipStore(repository: repo);
}

void main() {
  test('groupByCategory buckets uncategorized items into the fallback key',
      () {
    final items = [
      _item('a', categoryPath: 'AI 工程与架构'),
      _item('b', categoryPath: 'AI 工程与架构'),
      _item('c'),
    ];
    final groups = SearchPage.groupByCategory(items);
    expect(groups['AI 工程与架构']!.map((e) => e.id).toSet(), {'a', 'b'});
    expect(groups['未分类']!.map((e) => e.id).toSet(), {'c'});
  });

  test('groupByCategory lists named groups A–Z with fallback last', () {
    final items = [
      _item('a', categoryPath: '产品与交互设计'),
      _item('b', categoryPath: 'AI 工程与架构'),
      _item('c'),
      _item('d', categoryPath: 'AI 工程与架构'),
    ];
    final groups = SearchPage.groupByCategory(items);

    expect(groups.keys.toList(), ['AI 工程与架构', '产品与交互设计', '未分类']);
    expect(groups['AI 工程与架构']!.map((e) => e.id).toList(), ['b', 'd']);
    expect(groups['未分类']!.map((e) => e.id).toList(), ['c']);
  });

  test('exactMatch keeps verbatim case-insensitive substring hits', () {
    final items = [
      _item('a', title: 'Agent 上下文管理', tags: ['同步']),
      _item('b', title: '桌面端设计美学', excerpt: '离线队列与冲突合并'),
      _item('c', title: '无关条目'),
    ];

    expect(
      SearchPage.exactMatch(items, 'agent').map((e) => e.id).toSet(),
      {'a'},
    );
    expect(
      SearchPage.exactMatch(items, '离线队列').map((e) => e.id).toSet(),
      {'b'},
    );
    expect(
      SearchPage.exactMatch(items, '同步').map((e) => e.id).toSet(),
      {'a'},
    );
    expect(SearchPage.exactMatch(items, '').map((e) => e.id).toSet(),
        {'a', 'b', 'c'});
  });

  testWidgets('search page renders category groups, AI preview and source chips',
      (tester) async {
    final store = await _makeStore([
      _item('a',
          categoryPath: 'AI 工程与架构',
          excerpt: '总结长上下文下的检索与同步实践。',
          siteName: 'GitHub',
          tags: ['Agent架构']),
      _item('b', categoryPath: '产品与交互设计', siteName: '知乎专栏'),
      _item('c'),
    ]);
    await store.load();

    await tester.pumpWidget(MaterialApp(home: SearchPage(store: store)));
    await tester.pumpAndSettle();

    expect(find.text('AI 工程与架构'), findsOneWidget);
    expect(find.text('产品与交互设计'), findsOneWidget);
    expect(find.text('未分类'), findsOneWidget);
    expect(find.text('总结长上下文下的检索与同步实践。'), findsOneWidget);
    expect(find.text('全部'), findsOneWidget);
    expect(find.text('GitHub'), findsWidgets);
    expect(find.text('知乎专栏'), findsWidgets);
    expect(find.text('#Agent架构'), findsNothing); // chip label without # prefix
    expect(find.text('Agent架构'), findsOneWidget);
    store.dispose();
  });

  testWidgets('opening search keeps existing filters and shows a back button',
      (tester) async {
    final store = await _makeStore([
      _item('a', tags: ['AI'], categoryPath: 'AI/架构'),
    ]);
    await store.load();
    store.setTagFilter('AI');
    store.setCategoryFilter('AI/架构');

    await tester.pumpWidget(MaterialApp(home: SearchPage(store: store)));
    await tester.pumpAndSettle();

    // The search screen must not clear the home library filters on open.
    expect(store.activeTag, 'AI');
    expect(store.activeCategory, 'AI/架构');
    expect(find.byIcon(Icons.arrow_back), findsOneWidget);
  });

  testWidgets('first page shows a load-more footer; tapping exhausts it',
      (tester) async {
    final items = [
      for (var i = 0; i < 51; i++) _item('n$i', title: '条目 $i'),
    ];
    final store = await _makeStore(items);
    await store.load();

    await tester.pumpWidget(MaterialApp(home: SearchPage(store: store)));
    await tester.pumpAndSettle();

    // 50 per page: 51 matches leave one row for the footer disclosure.
    expect(find.text('加载更多（剩余 1 条）'), findsOneWidget);

    await tester.tap(find.text('加载更多（剩余 1 条）'));
    await tester.pumpAndSettle();

    expect(find.textContaining('加载更多'), findsNothing);
    expect(find.text('51 条结果'), findsOneWidget);
    store.dispose();
  });

  testWidgets('empty result list shows no load-more footer', (tester) async {
    final store = await _makeStore([]);
    await store.load();

    await tester.pumpWidget(MaterialApp(home: SearchPage(store: store)));
    await tester.pumpAndSettle();

    expect(find.textContaining('加载更多'), findsNothing);
    expect(find.text('0 条结果'), findsOneWidget);
    store.dispose();
  });

  testWidgets('results below one page show no load-more footer', (tester) async {
    final store = await _makeStore([
      for (var i = 0; i < 12; i++) _item('u$i', title: '条目 $i'),
    ]);
    await store.load();

    await tester.pumpWidget(MaterialApp(home: SearchPage(store: store)));
    await tester.pumpAndSettle();

    expect(find.textContaining('加载更多'), findsNothing);
    expect(find.text('12 条结果'), findsOneWidget);
    store.dispose();
  });

  testWidgets('exactly one page of results shows no load-more footer',
      (tester) async {
    final store = await _makeStore([
      for (var i = 0; i < 50; i++) _item('p$i', title: '条目 $i'),
    ]);
    await store.load();

    await tester.pumpWidget(MaterialApp(home: SearchPage(store: store)));
    await tester.pumpAndSettle();

    expect(find.textContaining('加载更多'), findsNothing);
    expect(find.text('50 条结果'), findsOneWidget);
    store.dispose();
  });

  testWidgets('deleting items below the disclosed count clamps the visible '
      'subset', (tester) async {
    final store = await _makeStore([
      for (var i = 0; i < 60; i++) _item('d$i', title: '条目 $i'),
    ]);
    await store.load();

    await tester.pumpWidget(MaterialApp(home: SearchPage(store: store)));
    await tester.pumpAndSettle();
    expect(find.text('加载更多（剩余 10 条）'), findsOneWidget);

    // Remove enough rows that the remaining total drops under the first-page
    // disclosure; the visible subset must clamp to the new total with no
    // footer and no negative remainder.
    for (var i = 25; i < 60; i++) {
      await store.delete('d$i');
    }
    await tester.pumpAndSettle();

    expect(find.textContaining('加载更多'), findsNothing);
    expect(find.text('25 条结果'), findsOneWidget);
    store.dispose();
  });

  testWidgets('typing narrows results through the store query', (tester) async {
    final store = await _makeStore([
      _item('a', title: 'Agent 上下文管理'),
      _item('b', title: '桌面端设计美学'),
    ]);
    await store.load();

    await tester.pumpWidget(MaterialApp(home: SearchPage(store: store)));
    await tester.pumpAndSettle();
    expect(find.text('Agent 上下文管理'), findsOneWidget);
    expect(find.text('桌面端设计美学'), findsOneWidget);

    await tester.enterText(find.byType(TextField), 'Agent');
    await tester.pumpAndSettle();

    expect(find.text('Agent 上下文管理'), findsOneWidget);
    expect(find.text('桌面端设计美学'), findsNothing);
    store.dispose();
  });
}
