import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pickclip/data/local/local_store.dart';
import 'package:pickclip/data/models/clip_item.dart';
import 'package:pickclip/data/models/item_revision.dart';
import 'package:pickclip/data/repositories/item_repository.dart';
import 'package:pickclip/features/settings/settings_page.dart';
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
  final local = _FakeLocalStore();
  final repo = ItemRepository(local: local);
  final store = ClipStore(repository: repo);
  await store.load();
  return store;
}

void main() {
  testWidgets('blocked sync channels render blocker notes with no onTap',
      (tester) async {
    final store = await _makeStore();
    await tester.pumpWidget(MaterialApp(home: SettingsPage(store: store)));
    await tester.pumpAndSettle();

    Future<void> reveal(String label) => tester.scrollUntilVisible(
          find.text(label),
          120,
          scrollable: find.byType(Scrollable).first,
        );

    for (final label in [
      'WebDAV / 坚果云',
      'S3 / Cloudflare R2 对象存储',
      '局域网直连（LAN）',
    ]) {
      await reveal(label);
      final tile = tester.widget<ListTile>(
        find.ancestor(of: find.text(label), matching: find.byType(ListTile)),
      );
      expect(tile.onTap, isNull, reason: '$label must stay disabled');
    }
    expect(find.textContaining('暂未接入'), findsWidgets);

    store.dispose();
  });

  testWidgets('blocked third-party importers are disabled placeholders',
      (tester) async {
    final store = await _makeStore();
    await tester.pumpWidget(MaterialApp(home: SettingsPage(store: store)));
    await tester.pumpAndSettle();

    Future<void> reveal(String label) => tester.scrollUntilVisible(
          find.text(label),
          120,
          scrollable: find.byType(Scrollable).first,
        );

    for (final label in [
      'Notion 工作区',
      'Readwise 高亮',
      'Pocket 收藏',
      'Obsidian 笔记库',
    ]) {
      await reveal(label);
      final tile = tester.widget<ListTile>(
        find.ancestor(of: find.text(label), matching: find.byType(ListTile)),
      );
      expect(tile.onTap, isNull, reason: '$label must stay disabled');
      expect(find.textContaining('暂未接入'), findsWidgets);
    }

    store.dispose();
  });
}
