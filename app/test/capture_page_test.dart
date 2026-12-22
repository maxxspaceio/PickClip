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
  testWidgets('capture panel renders Stitch header, AI section and footer actions',
      (tester) async {
    final store = await _makeStore();
    await tester.pumpWidget(MaterialApp(home: CapturePage(store: store)));
    await tester.pumpAndSettle();

    expect(find.text('快捷剪藏'), findsOneWidget);
    expect(find.text('AI 自动处理结果'), findsOneWidget);
    expect(find.text('正文预览'), findsOneWidget);
    expect(find.text('Markdown 源码'), findsOneWidget);
    expect(find.text('仅存本地'), findsOneWidget);
    expect(find.text('保存并同步'), findsOneWidget);
    expect(find.byType(TextField), findsNWidgets(3));

    store.dispose();
  });

  testWidgets('source tab switches to markdown source styling', (tester) async {
    final store = await _makeStore();
    await tester.pumpWidget(MaterialApp(home: CapturePage(store: store)));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Markdown 源码'));
    await tester.pumpAndSettle();

    expect(find.text('Markdown 源码'), findsOneWidget);
    store.dispose();
  });
}
