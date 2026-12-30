import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pickclip/app/window/app_window_controller.dart';
import 'package:pickclip/data/local/local_store.dart';
import 'package:pickclip/data/models/clip_item.dart';
import 'package:pickclip/data/models/item_revision.dart';
import 'package:pickclip/data/repositories/item_repository.dart';
import 'package:pickclip/features/home/home_page.dart';
import 'package:pickclip/state/clip_store.dart';

/// In-memory local store for widget tests (mirrors home_page_test.dart).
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

ClipStore _makeStore() {
  final repo = ItemRepository(local: _FakeLocalStore());
  return ClipStore(repository: repo);
}

void main() {
  testWidgets('title bar renders minimize, maximize and close caption buttons',
      (tester) async {
    final store = _makeStore();
    await tester.pumpWidget(
      MaterialApp(
        home: HomePage(store: store, windowController: NoopWindowController()),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byIcon(Icons.minimize), findsOneWidget);
    expect(find.byIcon(Icons.crop_square), findsOneWidget);
    expect(find.byIcon(Icons.close), findsOneWidget);

    store.dispose();
  });

  testWidgets('brand block mounts a drag gesture detector for window move',
      (tester) async {
    final store = _makeStore();
    await tester.pumpWidget(
      MaterialApp(
        home: HomePage(store: store, windowController: NoopWindowController()),
      ),
    );
    await tester.pumpAndSettle();

    // The brand logo + title block wraps a GestureDetector that starts the
    // window drag; search field, badges and action buttons sit outside it.
    final dragDetectors = tester
        .widgetList<GestureDetector>(find.byType(GestureDetector))
        .where((g) => g.onPanStart != null);
    expect(dragDetectors, isNotEmpty);

    store.dispose();
  });

  testWidgets('maximize button swaps to restore icon after toggle',
      (tester) async {
    final controller = NoopWindowController();
    final store = _makeStore();
    await tester.pumpWidget(
      MaterialApp(
        home: HomePage(store: store, windowController: controller),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byIcon(Icons.crop_square), findsOneWidget);
    expect(find.byIcon(Icons.unfold_more), findsNothing);

    await tester.tap(find.byIcon(Icons.crop_square));
    await tester.pumpAndSettle();

    expect(find.byIcon(Icons.unfold_more), findsOneWidget);
    expect(find.byIcon(Icons.crop_square), findsNothing);

    store.dispose();
  });

  testWidgets('minimize and close taps do not throw on the no-op controller',
      (tester) async {
    final store = _makeStore();
    await tester.pumpWidget(
      MaterialApp(
        home: HomePage(store: store, windowController: NoopWindowController()),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byIcon(Icons.minimize));
    await tester.pumpAndSettle();
    await tester.tap(find.byIcon(Icons.close));
    await tester.pumpAndSettle();

    store.dispose();
  });
}
