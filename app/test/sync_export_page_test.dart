import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pickclip/data/local/local_store.dart';
import 'package:pickclip/data/models/clip_item.dart';
import 'package:pickclip/data/models/item_revision.dart';
import 'package:pickclip/data/repositories/item_repository.dart';
import 'package:pickclip/features/sync/sync_export_page.dart';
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
  testWidgets('sync page renders vault card, import and export sections',
      (tester) async {
    final store = await _makeStore();
    await tester.pumpWidget(MaterialApp(home: SyncExportPage(store: store)));
    await tester.pumpAndSettle();

    expect(find.text('多端同步与数据导入导出'), findsOneWidget);
    expect(find.text('本地 Vault 与云端同步'), findsOneWidget);
    expect(find.text('多平台数据导入'), findsOneWidget);
    expect(find.text('全量与分类导出'), findsOneWidget);
    expect(find.text('立即同步'), findsOneWidget);

    // Background enrichment queue panel exposes waiting / running / failed
    // counts; an empty store starts idle with all counters at zero.
    expect(find.text('后台 AI 处理状态'), findsOneWidget);
    expect(find.text('待处理'), findsOneWidget);
    expect(find.text('处理中'), findsOneWidget);
    expect(find.text('失败'), findsOneWidget);
    expect(find.text('空闲'), findsOneWidget);
    expect(find.text('部分条目整理失败，可在列表中重试'), findsNothing);
    expect(find.text('WebDAV / 坚果云'), findsOneWidget);
    expect(find.text('S3 / Cloudflare R2 对象存储'), findsOneWidget);
    expect(find.text('局域网直连（LAN）'), findsOneWidget);
    expect(find.text('导出'), findsNWidgets(3));

    store.dispose();
  });
}
