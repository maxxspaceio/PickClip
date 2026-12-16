import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_common_ffi.dart';
import 'package:weaveclip/data/local/sqlite_local_store.dart';
import 'package:weaveclip/data/models/attachment.dart';
import 'package:weaveclip/data/models/clip_item.dart';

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

Attachment _att(String id, String itemId, String name,
    {DateTime? createdAt}) {
  final now = createdAt ?? DateTime.now().toUtc();
  return Attachment(
    id: id,
    userId: 'user-1',
    itemId: itemId,
    kind: 'image',
    storagePath: 'user-1/$itemId/$id-$name',
    fileName: name,
    mimeType: 'image/png',
    sizeBytes: 1024,
    createdAt: now,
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

  test('saveAttachment then loadAttachments returns it newest first',
      () async {
    final store = await openInMemory();
    await store.upsert(_item('item-1'));
    final base = DateTime.utc(2026, 12, 16, 8, 0);
    await store.saveAttachment(_att('a1', 'item-1', '旧图.png',
        createdAt: base));
    await store.saveAttachment(_att('a2', 'item-1', '新图.png',
        createdAt: base.add(const Duration(minutes: 1))));

    final list = await store.loadAttachments('item-1');
    expect(list.length, 2);
    expect(list.first.id, 'a2');
    expect(list.first.fileName, '新图.png');
    expect(list.first.mimeType, 'image/png');
    expect(list.first.sizeBytes, 1024);
  });

  test('loadAttachments only returns rows for the given item', () async {
    final store = await openInMemory();
    await store.upsert(_item('item-1'));
    await store.upsert(_item('item-2'));
    await store.saveAttachment(_att('a1', 'item-1', 'a.png'));
    await store.saveAttachment(_att('a2', 'item-2', 'b.png'));

    final list = await store.loadAttachments('item-1');
    expect(list.length, 1);
    expect(list.first.id, 'a1');
  });

  test('deleteAttachment removes the row', () async {
    final store = await openInMemory();
    await store.upsert(_item('item-1'));
    await store.saveAttachment(_att('a1', 'item-1', 'a.png'));

    await store.deleteAttachment('a1');
    expect(await store.loadAttachments('item-1'), isEmpty);
  });

  test('deleting an item cascades its attachments', () async {
    final store = await openInMemory();
    await store.upsert(_item('item-1'));
    await store.saveAttachment(_att('a1', 'item-1', 'a.png'));

    await store.delete('item-1');
    expect(await store.loadAttachments('item-1'), isEmpty);
    final all = await store.loadAllAttachments();
    expect(all.any((a) => a.itemId == 'item-1'), false);
  });

  test('upsert same attachment id replaces instead of duplicating', () async {
    final store = await openInMemory();
    await store.upsert(_item('item-1'));
    await store.saveAttachment(_att('a1', 'item-1', '旧.png'));
    await store.saveAttachment(_att('a1', 'item-1', '新.png'));

    final list = await store.loadAttachments('item-1');
    expect(list.length, 1);
    expect(list.first.fileName, '新.png');
  });
}
