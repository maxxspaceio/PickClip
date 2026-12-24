import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pickclip/data/local/local_store.dart';
import 'package:pickclip/data/models/clip_item.dart';
import 'package:pickclip/data/models/item_revision.dart';
import 'package:pickclip/data/repositories/item_repository.dart';
import 'package:pickclip/features/quick_panel/quick_panel.dart';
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

ClipItem _seed(String id) {
  final now = DateTime.utc(2026, 12, 21, 10);
  return ClipItem(
    id: id,
    userId: 'user-1',
    canonicalUrl: 'https://example.com/$id',
    url: 'https://example.com/$id',
    title: '最近剪藏 $id',
    clippedAt: now,
    createdAt: now,
    updatedAt: now,
  );
}

Future<ClipStore> _makeStore(List<ClipItem> seeds) async {
  final local = _FakeLocalStore();
  final repo = ItemRepository(local: local);
  for (final item in seeds) {
    await repo.add(item);
  }
  return ClipStore(repository: repo);
}

void main() {
  testWidgets('panel lists recent clips and forwards selection to onOpenItem',
      (tester) async {
    final store = await _makeStore([_seed('r1')]);
    await store.load();
    final opened = <String>[];

    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: QuickPanel(store: store, onOpenItem: opened.add),
      ),
    ));
    await tester.pumpAndSettle();

    expect(find.text('最近剪藏 r1'), findsOneWidget);

    await tester.tap(find.text('最近剪藏 r1'));
    await tester.pumpAndSettle();

    expect(opened, ['r1']);
    store.dispose();
  });

  testWidgets('quick capture creates a clip and shows the AI preview card',
      (tester) async {
    final store = await _makeStore([]);
    await store.load();
    final before = store.items.length;

    await tester.pumpWidget(MaterialApp(
      home: Scaffold(body: QuickPanel(store: store)),
    ));
    await tester.pumpAndSettle();

    await tester.enterText(find.byType(TextField), 'https://example.com/notes');
    await tester.tap(find.text('仅保存到本地'));
    await tester.pumpAndSettle();

    expect(store.items.length, greaterThan(before));
    expect(find.text('AI 处理结果'), findsOneWidget);
    // Empty excerpt is rendered as a pending state, not a finished summary.
    expect(find.text('整理中，摘要稍后生成…'), findsOneWidget);
    store.dispose();
  });

  testWidgets('empty URL shows an inline error and does not capture',
      (tester) async {
    final store = await _makeStore([]);
    await store.load();

    await tester.pumpWidget(MaterialApp(
      home: Scaffold(body: QuickPanel(store: store)),
    ));
    await tester.pumpAndSettle();

    await tester.tap(find.text('仅保存到本地'));
    await tester.pumpAndSettle();

    expect(find.text('请粘贴要剪藏的链接'), findsOneWidget);
    expect(store.items, isEmpty);
    store.dispose();
  });
}
