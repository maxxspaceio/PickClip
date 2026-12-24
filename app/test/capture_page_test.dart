import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pickclip/data/local/local_store.dart';
import 'package:pickclip/data/models/clip_item.dart';
import 'package:pickclip/data/models/item_revision.dart';
import 'package:pickclip/data/repositories/item_repository.dart';
import 'package:pickclip/features/capture/capture_page.dart';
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

Future<ClipStore> _makeStore() async {
  final repo = ItemRepository(local: _FakeLocalStore());
  return ClipStore(repository: repo);
}

void main() {
  testWidgets('capture panel renders placeholder AI section and local save label',
      (tester) async {
    final store = await _makeStore();
    await tester.pumpWidget(MaterialApp(home: CapturePage(store: store)));
    await tester.pumpAndSettle();

    expect(find.text('快捷剪藏'), findsOneWidget);
    expect(find.text('AI 自动整理'), findsOneWidget);
    expect(find.text('未分类（保存后生成）'), findsOneWidget);
    expect(find.text('正文预览'), findsOneWidget);
    expect(find.text('Markdown 源码'), findsOneWidget);
    expect(find.text('仅存本地'), findsOneWidget);
    // Unsigned-in store: primary button reflects a local-only save.
    expect(find.text('仅保存到本地'), findsOneWidget);
    expect(find.text('保存并同步'), findsNothing);
    expect(find.text('+ 添加'), findsOneWidget);
    // URL and title fields remain editable; body renders as preview/source.
    expect(find.byType(TextField), findsNWidgets(2));

    store.dispose();
  });

  testWidgets('source tab renders the raw text as a selectable monospace view',
      (tester) async {
    final store = await _makeStore();
    await tester.pumpWidget(MaterialApp(home: CapturePage(store: store)));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Markdown 源码'));
    await tester.pumpAndSettle();

    expect(find.text('Markdown 源码'), findsOneWidget);
    expect(find.byType(SelectableText), findsOneWidget);
    store.dispose();
  });

  testWidgets('tag dialog adds pending tag chips without saving a fake tag',
      (tester) async {
    final store = await _makeStore();
    await tester.pumpWidget(MaterialApp(home: CapturePage(store: store)));
    await tester.pumpAndSettle();

    expect(find.text('#flutter'), findsNothing);
    await tester.tap(find.text('+ 添加'));
    await tester.pumpAndSettle();

    final dialogField = find.descendant(
      of: find.byType(AlertDialog),
      matching: find.byType(TextField),
    );
    await tester.enterText(dialogField, 'flutter, dart');
    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();

    expect(find.text('#flutter'), findsOneWidget);
    expect(find.text('#dart'), findsOneWidget);
    store.dispose();
  });
}
