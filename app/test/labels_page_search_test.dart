import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pickclip/data/local/local_store.dart';
import 'package:pickclip/data/models/clip_item.dart';
import 'package:pickclip/data/models/item_revision.dart';
import 'package:pickclip/data/repositories/item_repository.dart';
import 'package:pickclip/features/collections/collections_page.dart';
import 'package:pickclip/features/labels/label_filter.dart';
import 'package:pickclip/features/tags/tags_page.dart';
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
  List<String> tags = const [],
  List<String> collections = const [],
  String? categoryPath,
}) {
  final now = DateTime.utc(2026, 12, 21, 10);
  return ClipItem(
    id: id,
    userId: 'user-1',
    canonicalUrl: 'https://example.com/$id',
    url: 'https://example.com/$id',
    title: 'Sample $id',
    tagIds: tags,
    collectionIds: collections,
    categoryPath: categoryPath,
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
  group('TagsPage.filterByName', () {
    test('empty query returns all counts unchanged', () {
      final counts = {'AI': 3, '设计': 2, '阅读': 1};
      expect(TagsPage.filterByName(counts, ''), counts);
      expect(TagsPage.filterByName(counts, '   '), counts);
    });

    test('matches case-insensitive substring and keeps counts', () {
      final counts = {'AI 架构': 3, '设计美学': 2, '阅读笔记': 1};
      final hit = TagsPage.filterByName(counts, 'ai');
      expect(hit, {'AI 架构': 3});
      expect(TagsPage.filterByName(counts, '笔记'), {'阅读笔记': 1});
      expect(TagsPage.filterByName(counts, '不存在'), isEmpty);
    });

    test('filterByName keeps names matching every query token', () {
      final counts = {'AI 架构': 3, 'AI 设计': 2, '阅读笔记': 1};
      expect(TagsPage.filterByName(counts, 'ai 架构'), {'AI 架构': 3});
      expect(TagsPage.filterByName(counts, 'AI 设计'), {'AI 设计': 2});
      expect(TagsPage.filterByName(counts, 'ai 笔记'), isEmpty);
    });
  });

  group('CollectionsPage filter helpers', () {
    test('filterByName keeps matching collections with counts', () {
      final counts = {'读书': 2, '工作项目': 1, '设计参考': 4};
      expect(CollectionsPage.filterByName(counts, '读'), {'读书': 2});
      expect(CollectionsPage.filterByName(counts, '项目'), {'工作项目': 1});
      expect(CollectionsPage.filterByName(counts, ''), counts);
    });

    test('filterPaths keeps matching AI category paths', () {
      const paths = ['AI/架构', '产品/交互', '设计/视觉'];
      expect(CollectionsPage.filterPaths(paths, 'ai'), ['AI/架构']);
      expect(CollectionsPage.filterPaths(paths, '交互'), ['产品/交互']);
      expect(CollectionsPage.filterPaths(paths, ''), paths);
      expect(CollectionsPage.filterPaths(paths, '缺失'), isEmpty);
    });

    test('filterPaths keeps paths matching every query token', () {
      const paths = ['AI/架构 前沿', 'AI/产品 交互', '设计/视觉'];
      expect(CollectionsPage.filterPaths(paths, 'ai 架构'), ['AI/架构 前沿']);
      expect(CollectionsPage.filterPaths(paths, 'ai 交互'), ['AI/产品 交互']);
      expect(CollectionsPage.filterPaths(paths, 'ai 视觉'), isEmpty);
    });

    test('sortPaths orders paths case-insensitively and keeps empty input', () {
      const input = ['设计/视觉', 'AI/架构', '产品/交互'];
      expect(CollectionsPage.sortPaths(input),
          ['AI/架构', '产品/交互', '设计/视觉']);
      expect(CollectionsPage.sortPaths(const []), isEmpty);
    });
  });

  group('shared label filter invariants', () {
    const counts = {'Gamma': 3, 'Alpha': 2, 'Beta': 1, '阅读笔记': 2};

    test('retained counts match the source; unmatched labels are dropped', () {
      final filtered = filterLabelCounts(counts, 'alpha');
      expect(filtered, {'Alpha': 2});
      for (final entry in filtered.entries) {
        expect(entry.value, counts[entry.key]);
      }
    });

    test('filtered order follows count desc then name case-insensitive asc', () {
      final ordered = sortLabelCounts(counts.entries);
      expect(ordered.map((e) => e.key).toList(),
          ['Gamma', 'Alpha', '阅读笔记', 'Beta']);
    });

    test('sortLabelCounts tie-breaks equal counts by name ignoring case', () {
      final ordered = sortLabelCounts(const {
        'Beta': 2,
        'Alpha': 2,
        'gamma': 3,
      }.entries);
      expect(ordered.map((e) => e.key).toList(), ['gamma', 'Alpha', 'Beta']);
    });

    test('matchesAllTokens collapses internal whitespace on both sides', () {
      expect(matchesAllTokens('AI  架构 前沿', 'ai 架构'), isTrue);
      expect(matchesAllTokens('阅读笔记', '阅读  笔记'), isTrue);
      expect(matchesAllTokens('设计美学', '设计 笔记'), isFalse);
      expect(matchesAllTokens('设计美学', '   '), isTrue);
    });
  });

  test('store tag and collection filtered counts preserve source and shared order',
      () async {
    final store = await _makeStore([
      _item('i1', tags: ['Alpha'], collections: ['Alpha']),
      _item('i2', tags: ['Alpha'], collections: ['Beta']),
      _item('i3', tags: ['Beta'], collections: ['Beta']),
    ]);
    await store.load();

    final tagFiltered = TagsPage.filterByName(store.tagCounts, 'a');
    expect(tagFiltered['Alpha'], store.tagCounts['Alpha']);
    expect(tagFiltered['Beta'], store.tagCounts['Beta']);
    final expectedTagOrder = sortLabelCounts(
      store.tagCounts.entries
          .where((e) => matchesAllTokens(e.key, 'a')),
    ).map((e) => e.key);
    expect(sortLabelCounts(tagFiltered.entries).map((e) => e.key),
        expectedTagOrder);

    final colFiltered = CollectionsPage.filterByName(store.collectionCounts, 'a');
    expect(colFiltered['Alpha'], store.collectionCounts['Alpha']);
    expect(colFiltered['Beta'], store.collectionCounts['Beta']);
    final expectedColOrder = sortLabelCounts(
      store.collectionCounts.entries
          .where((e) => matchesAllTokens(e.key, 'a')),
    ).map((e) => e.key);
    expect(sortLabelCounts(colFiltered.entries).map((e) => e.key),
        expectedColOrder);
  });

  testWidgets('tags page search narrows the visible labels', (tester) async {
    final store = await _makeStore([
      _item('i1', tags: ['AI 架构']),
      _item('i2', tags: ['AI 架构']),
      _item('i3', tags: ['阅读笔记']),
      _item('i4', tags: ['设计美学']),
    ]);
    await store.load();

    await tester.pumpWidget(MaterialApp(home: TagsPage(store: store)));
    await tester.pumpAndSettle();

    expect(find.text('AI 架构'), findsOneWidget);
    expect(find.text('阅读笔记'), findsOneWidget);
    expect(find.text('设计美学'), findsOneWidget);

    await tester.enterText(find.byType(TextField), '笔记');
    await tester.pumpAndSettle();

    expect(find.text('阅读笔记'), findsOneWidget);
    expect(find.text('AI 架构'), findsNothing);
    expect(find.text('设计美学'), findsNothing);

    // Clearing the query restores the full list.
    await tester.enterText(find.byType(TextField), '');
    await tester.pumpAndSettle();
    expect(find.text('设计美学'), findsOneWidget);
    store.dispose();
  });

  testWidgets('collections page search narrows collections and categories',
      (tester) async {
    final store = await _makeStore([
      _item('i1', collections: ['读书'], categoryPath: 'AI/架构'),
      _item('i2', collections: ['工作项目'], categoryPath: '产品/交互'),
      _item('i3', collections: ['设计参考'], categoryPath: '设计/视觉'),
    ]);
    await store.load();

    await tester.pumpWidget(MaterialApp(home: CollectionsPage(store: store)));
    await tester.pumpAndSettle();

    expect(find.text('读书'), findsOneWidget);
    expect(find.text('工作项目'), findsOneWidget);
    expect(find.text('设计参考'), findsOneWidget);
    expect(find.text('AI/架构'), findsOneWidget);
    expect(find.text('产品/交互'), findsOneWidget);
    expect(find.text('设计/视觉'), findsOneWidget);

    await tester.enterText(find.byType(TextField), 'AI');
    await tester.pumpAndSettle();

    expect(find.text('AI/架构'), findsOneWidget);
    expect(find.text('读书'), findsNothing);
    expect(find.text('工作项目'), findsNothing);
    expect(find.text('设计参考'), findsNothing);
    expect(find.text('产品/交互'), findsNothing);
    expect(find.text('设计/视觉'), findsNothing);

    await tester.enterText(find.byType(TextField), '缺失词');
    await tester.pumpAndSettle();
    expect(find.text('无匹配集合'), findsOneWidget);
    store.dispose();
  });

  testWidgets('embedded tags pane renders no nested chrome and highlights selection',
      (tester) async {
    final store = await _makeStore([
      _item('i1', tags: ['AI 架构']),
      _item('i2', tags: ['阅读笔记']),
    ]);
    await store.load();

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: TagsPage(store: store, onApplied: () {})),
      ),
    );
    await tester.pumpAndSettle();

    // Embedded inside the home pane: no extra Scaffold/AppBar of its own.
    expect(find.byType(AppBar), findsNothing);
    expect(find.text('AI 架构'), findsOneWidget);
    expect(find.text('阅读笔记'), findsOneWidget);

    await tester.tap(find.text('AI 架构'));
    await tester.pumpAndSettle();
    expect(store.activeTag, 'AI 架构');
    final selectedTags = tester
        .widgetList<ListTile>(find.byType(ListTile))
        .where((tile) => tile.selected)
        .toList();
    expect(selectedTags, hasLength(1));

    // Tapping the active label again clears the filter.
    await tester.tap(find.text('AI 架构'));
    await tester.pumpAndSettle();
    expect(store.activeTag, isNull);
    store.dispose();
  });

  testWidgets('embedded collections pane highlights active collection and category',
      (tester) async {
    final store = await _makeStore([
      _item('i1', collections: ['读书'], categoryPath: 'AI/架构'),
      _item('i2', collections: ['工作项目'], categoryPath: '产品/交互'),
    ]);
    await store.load();

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: CollectionsPage(store: store, onApplied: () {})),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byType(AppBar), findsNothing);
    expect(find.text('读书'), findsOneWidget);
    expect(find.text('AI/架构'), findsOneWidget);

    await tester.tap(find.text('读书'));
    await tester.pumpAndSettle();
    expect(store.activeCollection, '读书');
    expect(
      tester
          .widgetList<ListTile>(find.byType(ListTile))
          .where((tile) => tile.selected)
          .length,
      1,
    );

    await tester.tap(find.text('AI/架构'));
    await tester.pumpAndSettle();
    expect(store.activeCategory, 'AI/架构');
    expect(store.activeCollection, '读书');
    expect(
      tester
          .widgetList<ListTile>(find.byType(ListTile))
          .where((tile) => tile.selected)
          .length,
      2,
    );
    store.dispose();
  });
}
