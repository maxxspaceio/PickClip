import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_common_ffi.dart';
import 'package:weaveclip/data/local/sqlite_local_store.dart';
import 'package:weaveclip/data/models/clip_item.dart';
import 'package:weaveclip/data/models/highlight.dart';

ClipItem _item(String id) {
  final now = DateTime.now().toUtc();
  return ClipItem(
    id: id,
    userId: 'user-1',
    canonicalUrl: 'https://example.com/$id',
    url: 'https://example.com/$id',
    title: '文章 $id',
    content: '正文-$id',
    clippedAt: now,
    createdAt: now,
    updatedAt: now,
  );
}

Highlight _hl(String id, String itemId, String quote,
    {String? color, DateTime? createdAt}) {
  final now = createdAt ?? DateTime.now().toUtc();
  return Highlight(
    id: id,
    userId: 'user-1',
    itemId: itemId,
    quote: quote,
    context: '上下文-$id',
    position: {'paragraph': 3, 'offset': 12},
    color: color ?? 'yellow',
    createdAt: now,
    updatedAt: now,
  );
}

void main() {
  setUpAll(() {
    sqfliteFfiInit();
  });

  Future<SqliteLocalStore> openInMemory() async {
    return SqliteLocalStore.open(
      factory: databaseFactoryFfi,
      databasePath: ':memory:',
    );
  }

  test('saveHighlight then loadHighlights returns it newest first', () async {
    final store = await openInMemory();
    await store.upsert(_item('item-1'));
    final base = DateTime.utc(2026, 12, 16, 8, 0);
    await store.saveHighlight(
        _hl('h1', 'item-1', '第一句', createdAt: base));
    await store.saveHighlight(
        _hl('h2', 'item-1', '第二句', createdAt: base.add(const Duration(minutes: 1))));

    final list = await store.loadHighlights('item-1');
    expect(list.length, 2);
    expect(list.first.id, 'h2');
    expect(list.first.quote, '第二句');
    expect(list.first.context, '上下文-h2');
    expect(list.first.position, {'paragraph': 3, 'offset': 12});
    expect(list.first.color, 'yellow');
  });

  test('loadHighlights only returns rows for the given item', () async {
    final store = await openInMemory();
    await store.upsert(_item('item-1'));
    await store.upsert(_item('item-2'));
    await store.saveHighlight(_hl('h1', 'item-1', 'A'));
    await store.saveHighlight(_hl('h2', 'item-2', 'B'));

    final list = await store.loadHighlights('item-1');
    expect(list.length, 1);
    expect(list.first.id, 'h1');
  });

  test('deleteHighlight removes the row', () async {
    final store = await openInMemory();
    await store.upsert(_item('item-1'));
    await store.saveHighlight(_hl('h1', 'item-1', 'A'));

    await store.deleteHighlight('h1');
    expect(await store.loadHighlights('item-1'), isEmpty);
  });

  test('deleting an item cascades its highlights', () async {
    final store = await openInMemory();
    await store.upsert(_item('item-1'));
    await store.saveHighlight(_hl('h1', 'item-1', 'A'));

    await store.delete('item-1');
    expect(await store.loadHighlights('item-1'), isEmpty);
    final all = await store.loadAllHighlights();
    expect(all.any((h) => h.itemId == 'item-1'), false);
  });

  test('upsert same highlight id replaces instead of duplicating', () async {
    final store = await openInMemory();
    await store.upsert(_item('item-1'));
    await store.saveHighlight(_hl('h1', 'item-1', '旧引文'));
    await store.saveHighlight(_hl('h1', 'item-1', '新引文'));

    final list = await store.loadHighlights('item-1');
    expect(list.length, 1);
    expect(list.first.quote, '新引文');
  });
}
