import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pickclip/app/ui/pick_components.dart';
import 'package:pickclip/core/utils/clip_format.dart';
import 'package:pickclip/data/local/local_store.dart';
import 'package:pickclip/data/models/clip_item.dart';
import 'package:pickclip/data/models/item_revision.dart';
import 'package:pickclip/data/repositories/item_repository.dart';
import 'package:pickclip/features/collections/collections_page.dart';
import 'package:pickclip/features/home/home_page.dart';
import 'package:pickclip/features/tags/tags_page.dart';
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

ClipItem _item(String id, String title) {
  final now = DateTime.now().toUtc();
  return ClipItem(
    id: id,
    userId: 'user-1',
    canonicalUrl: 'https://example.com/$id',
    url: 'https://example.com/$id',
    title: title,
    clippedAt: now,
    createdAt: now,
    updatedAt: now,
  );
}

ClipStore _makeStore() {
  final repo = ItemRepository(local: _FakeLocalStore());
  return ClipStore(repository: repo);
}

void main() {
  testWidgets('empty library shows the add-first empty state', (tester) async {
    final store = _makeStore();
    await tester.pumpWidget(MaterialApp(home: HomePage(store: store)));
    await tester.pumpAndSettle();

    expect(find.text('还没有剪藏内容，点右下角添加链接'), findsOneWidget);
    expect(find.byIcon(Icons.clear), findsNothing);
    store.dispose();
  });

  testWidgets('active query with no match shows a no-result state', (tester) async {
    final store = _makeStore();
    await tester.pumpWidget(MaterialApp(home: HomePage(store: store)));
    await tester.pumpAndSettle();

    await tester.enterText(find.byType(TextField), 'xyz');
    await tester.pumpAndSettle();

    expect(find.text('没有找到匹配「xyz」的内容'), findsOneWidget);
    expect(find.byIcon(Icons.clear), findsOneWidget);

    await tester.tap(find.byIcon(Icons.clear));
    await tester.pumpAndSettle();

    expect(find.text('还没有剪藏内容，点右下角添加链接'), findsOneWidget);
    store.dispose();
  });

  testWidgets('wide layout renders sidebar, list and detail pane',
      (tester) async {
    final local = _FakeLocalStore();
    final repo = ItemRepository(local: local);
    final store = ClipStore(repository: repo);
    await repo.add(_item('item-1', '第一篇剪藏'));
    await repo.add(_item('item-2', '第二篇剪藏'));

    tester.view.physicalSize = const Size(1200, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    await tester.pumpWidget(MaterialApp(home: HomePage(store: store)));
    await tester.pumpAndSettle();

    expect(find.text('个人知识库'), findsOneWidget);
    expect(find.text('全部剪藏'), findsWidgets);
    expect(find.text('第一篇剪藏'), findsOneWidget);
    expect(find.text('选择一条剪藏查看详情'), findsOneWidget);

    await tester.tap(find.text('第一篇剪藏'));
    await tester.pumpAndSettle();

    expect(find.text('选择一条剪藏查看详情'), findsNothing);
    // Embedded reader toolbar renders the Stitch-style open-original action.
    expect(find.text('打开原网页'), findsOneWidget);
    store.dispose();
  });

  testWidgets('rail switches tags and collections panes in place without push',
      (tester) async {
    final local = _FakeLocalStore();
    final repo = ItemRepository(local: local);
    final store = ClipStore(repository: repo);
    await repo.add(_item('item-1', '第一篇剪藏'));
    await repo.add(_item('item-2', '第二篇剪藏'));

    tester.view.physicalSize = const Size(1200, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    await tester.pumpWidget(MaterialApp(home: HomePage(store: store)));
    await tester.pumpAndSettle();

    // No standalone search rail entry; library pane renders by default.
    expect(find.text('全局搜索'), findsNothing);
    expect(find.byType(TagsPage), findsNothing);
    expect(find.byType(CollectionsPage), findsNothing);

    await tester.tap(find.text('标签'));
    await tester.pumpAndSettle();
    expect(find.byType(TagsPage), findsOneWidget);
    expect(find.byType(CollectionsPage), findsNothing);

    await tester.tap(find.text('集合'));
    await tester.pumpAndSettle();
    expect(find.byType(TagsPage), findsNothing);
    expect(find.byType(CollectionsPage), findsOneWidget);

    store.dispose();
  });

  testWidgets('narrow screen shows bottom navigation and drawer destinations',
      (tester) async {
    final store = _makeStore();
    tester.view.physicalSize = const Size(800, 700);
    tester.view.devicePixelRatio = 1;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    await tester.pumpWidget(MaterialApp(home: HomePage(store: store)));
    await tester.pumpAndSettle();

    expect(find.byType(NavigationBar), findsOneWidget);
    expect(find.text('库'), findsOneWidget);
    expect(find.text('新建'), findsOneWidget);
    expect(find.text('更多'), findsOneWidget);
    // Global search has no bottom-bar entry; it opens only from the top field.
    expect(find.text('搜索'), findsNothing);
    expect(find.text('全局搜索'), findsNothing);

    // The drawer exposes tags, collections, sync/export and settings.
    final scaffold = tester.state<ScaffoldState>(find.byType(Scaffold).first);
    scaffold.openDrawer();
    await tester.pumpAndSettle();
    expect(find.byType(Drawer), findsOneWidget);
    expect(find.text('标签'), findsOneWidget);
    expect(find.text('集合'), findsOneWidget);
    expect(find.text('同步与导入导出'), findsOneWidget);
    expect(find.text('设置'), findsOneWidget);
    expect(find.text('全局搜索'), findsNothing);
    store.dispose();
  });

  testWidgets('clipped items render as tiles', (tester) async {
    final local = _FakeLocalStore();
    final repo = ItemRepository(local: local);
    final store = ClipStore(repository: repo);
    await repo.add(_item('item-1', '第一篇剪藏'));
    await repo.add(_item('item-2', '第二篇剪藏'));

    await tester.pumpWidget(MaterialApp(home: HomePage(store: store)));
    await tester.pumpAndSettle();

    expect(find.text('第一篇剪藏'), findsOneWidget);
    expect(find.text('第二篇剪藏'), findsOneWidget);
    store.dispose();
  });

  testWidgets('keyed tiles persist across a store mutation without losing '
      'rows', (tester) async {
    final local = _FakeLocalStore();
    final repo = ItemRepository(local: local);
    final store = ClipStore(repository: repo);
    await repo.add(_item('item-1', '第一篇剪藏'));
    await repo.add(_item('item-2', '第二篇剪藏'));

    await tester.pumpWidget(MaterialApp(home: HomePage(store: store)));
    await tester.pumpAndSettle();
    expect(find.text('第一篇剪藏'), findsOneWidget);
    expect(find.text('第二篇剪藏'), findsOneWidget);

    // A sort notification rebuilds the list; the id-keyed cards keep their
    // rows rather than dropping or duplicating tiles.
    store.cycleSortOrder();
    await tester.pumpAndSettle();
    expect(find.text('第一篇剪藏'), findsOneWidget);
    expect(find.text('第二篇剪藏'), findsOneWidget);
    store.dispose();
  });

  testWidgets('failed item card renders the persisted enrichment detail',
      (tester) async {
    final local = _FakeLocalStore();
    final repo = ItemRepository(local: local);
    final store = ClipStore(repository: repo);
    final now = DateTime.now().toUtc();
    await repo.add(ClipItem(
      id: 'fail-1',
      userId: 'user-1',
      canonicalUrl: 'https://example.com/fail-1',
      url: 'https://example.com/fail-1',
      title: '失败条目',
      clippedAt: now,
      createdAt: now,
      updatedAt: now,
      metadata: const {
        'enrichmentError': true,
        'enrichmentErrorDetail': 'organizer unavailable',
      },
    ));

    await tester.pumpWidget(MaterialApp(home: HomePage(store: store)));
    await tester.pumpAndSettle();

    expect(find.text('整理失败'), findsOneWidget);
    expect(find.text('organizer unavailable'), findsOneWidget);
    store.dispose();
  });

  testWidgets('failed item with empty detail shows badge only', (tester) async {
    final local = _FakeLocalStore();
    final repo = ItemRepository(local: local);
    final store = ClipStore(repository: repo);
    final now = DateTime.now().toUtc();
    await repo.add(ClipItem(
      id: 'fail-2',
      userId: 'user-1',
      canonicalUrl: 'https://example.com/fail-2',
      url: 'https://example.com/fail-2',
      title: '无明细失败条目',
      clippedAt: now,
      createdAt: now,
      updatedAt: now,
      metadata: const {'enrichmentError': true},
    ));

    await tester.pumpWidget(MaterialApp(home: HomePage(store: store)));
    await tester.pumpAndSettle();

    expect(find.text('整理失败'), findsOneWidget);
    expect(find.byIcon(Icons.error_outline), findsOneWidget);
    store.dispose();
  });

  testWidgets('status filter narrows the list and exposes a removable chip',
      (tester) async {
    final local = _FakeLocalStore();
    final repo = ItemRepository(local: local);
    final store = ClipStore(repository: repo);
    final now = DateTime.now().toUtc();
    ClipItem statusRow(String id, String title, Map<String, dynamic> metadata) =>
        ClipItem(
          id: id,
          userId: 'user-1',
          canonicalUrl: 'https://example.com/$id',
          url: 'https://example.com/$id',
          title: title,
          metadata: metadata,
          clippedAt: now,
          createdAt: now,
          updatedAt: now,
        );
    await repo.add(statusRow('pending-1', '待整理条目',
        const {'enrichmentPending': true}));
    await repo.add(statusRow('failed-1', '失败条目',
        const {'enrichmentError': true}));
    await repo.add(statusRow('ready-1', '就绪条目', const {}));

    await tester.pumpWidget(MaterialApp(home: HomePage(store: store)));
    await tester.pumpAndSettle();

    expect(find.text('待整理条目'), findsOneWidget);
    expect(find.text('失败条目'), findsOneWidget);
    expect(find.text('就绪条目'), findsOneWidget);

    await tester.tap(find.byIcon(Icons.verified_outlined));
    await tester.pumpAndSettle();
    await tester.tap(
      find.descendant(
        of: find.byType(PopupMenuItem<String>),
        matching: find.text('整理失败'),
      ),
    );
    await tester.pumpAndSettle();

    expect(store.activeStatusFilter, ItemStatusFilter.failed);
    expect(find.text('失败条目'), findsOneWidget);
    expect(find.text('待整理条目'), findsNothing);
    expect(find.text('就绪条目'), findsNothing);

    final statusChips = tester
        .widgetList<TagChip>(find.byType(TagChip))
        .where((chip) => chip.label == '整理失败')
        .toList();
    expect(statusChips, hasLength(1));

    // Clearing the chip restores the full library.
    statusChips.single.onRemove!();
    await tester.pumpAndSettle();
    expect(store.activeStatusFilter, isNull);
    expect(find.text('待整理条目'), findsOneWidget);
    expect(find.text('就绪条目'), findsOneWidget);
    store.dispose();
  });

  group('formatClipTime', () {
    final now = DateTime(2026, 12, 24, 12, 0);

    test('today shows HH:mm', () {
      expect(
        formatClipTime(DateTime(2026, 12, 24, 9, 5), nowValue: now),
        '09:05',
      );
    });

    test('yesterday shows 昨天 HH:mm', () {
      expect(
        formatClipTime(DateTime(2026, 12, 23, 18, 20), nowValue: now),
        '昨天 18:20',
      );
    });

    test('earlier this year shows MM-dd', () {
      expect(
        formatClipTime(DateTime(2026, 3, 10, 11, 0), nowValue: now),
        '03-10',
      );
    });

    test('older than this year shows year and time', () {
      expect(
        formatClipTime(DateTime(2025, 11, 2, 8, 40), nowValue: now),
        '2025-11-02 08:40',
      );
    });
  });
}
