import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_common_ffi.dart';
import 'package:weaveclip/data/local/local_store.dart';
import 'package:weaveclip/data/local/sqlite_local_store.dart';
import 'package:weaveclip/data/models/clip_item.dart';

ClipItem _item(String id, String title, {List<String> tags = const []}) {
  final now = DateTime.now().toUtc();
  return ClipItem(
    id: id,
    userId: 'user-1',
    canonicalUrl: 'https://example.com/$id',
    url: 'https://example.com/$id',
    title: title,
    excerpt: '摘要-$id',
    content: '正文-$id',
    tagIds: tags,
    clippedAt: now,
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

  test('upsert then load returns the item with tags preserved', () async {
    final store = await openInMemory();
    await store.upsert(_item('a', '文章A', tags: ['科技', 'AI']));

    final items = await store.loadItems();
    expect(items.length, 1);
    expect(items.first.id, 'a');
    expect(items.first.title, '文章A');
    expect(items.first.tagIds, ['科技', 'AI']);
    expect(items.first.excerpt, '摘要-a');
  });

  test('upsert same id replaces the row instead of duplicating', () async {
    final store = await openInMemory();
    await store.upsert(_item('a', '旧标题'));
    await store.upsert(_item('a', '新标题'));

    final items = await store.loadItems();
    expect(items.length, 1);
    expect(items.first.title, '新标题');
  });

  test('delete removes the row', () async {
    final store = await openInMemory();
    await store.upsert(_item('a', '文章A'));
    await store.delete('a');

    expect(await store.loadItems(), isEmpty);
  });

  test('saveItems replaces the whole table', () async {
    final store = await openInMemory();
    await store.upsert(_item('a', 'A'));
    await store.upsert(_item('b', 'B'));
    await store.saveItems([_item('c', 'C')]);

    final items = await store.loadItems();
    expect(items.map((e) => e.id), ['c']);
  });

  test('searchFts matches CJK substring and Latin words', () async {
    final store = await openInMemory();
    final now = DateTime.now().toUtc();
    await store.upsert(ClipItem(
      id: 'a',
      userId: 'user-1',
      canonicalUrl: 'https://example.com/a',
      url: 'https://example.com/a',
      title: '剪藏测试文章',
      excerpt: '关于知识管理的摘要',
      content: '这是一段关于足球与AI的正文',
      tagIds: ['科技', '足球'],
      clippedAt: now,
      createdAt: now,
      updatedAt: now,
    ));
    await store.upsert(ClipItem(
      id: 'b',
      userId: 'user-1',
      canonicalUrl: 'https://example.com/b',
      url: 'https://example.com/b',
      title: 'Arsenal match report',
      content: 'premier league football',
      clippedAt: now,
      createdAt: now,
      updatedAt: now,
    ));

    expect(await store.searchFts('剪藏'), ['a']);
    expect(await store.searchFts('藏测'), ['a']); // bigram substring
    expect(await store.searchFts('足球'), ['a']);
    expect(await store.searchFts('arsenal'), ['b']);
    expect(await store.searchFts('football'), ['b']);
    expect(await store.searchFts('不存在的词'), isEmpty);
  });

  test('searchFts excludes soft-deleted items', () async {
    final store = await openInMemory();
    final now = DateTime.now().toUtc();
    await store.upsert(ClipItem(
      id: 'a',
      userId: 'user-1',
      canonicalUrl: 'https://example.com/a',
      url: 'https://example.com/a',
      title: '待删除文章',
      content: '剪藏内容',
      clippedAt: now,
      createdAt: now,
      updatedAt: now,
    ));
    await store.upsert(ClipItem(
      id: 'a',
      userId: 'user-1',
      canonicalUrl: 'https://example.com/a',
      url: 'https://example.com/a',
      title: '待删除文章',
      content: '剪藏内容',
      deletedAt: now,
      clippedAt: now,
      createdAt: now,
      updatedAt: now,
    ));

    expect(await store.searchFts('剪藏'), isEmpty);
  });

  test('delete removes FTS row and saveItems rebuilds index', () async {
    final store = await openInMemory();
    final now = DateTime.now().toUtc();
    ClipItem mk(String id, String title) => ClipItem(
          id: id,
          userId: 'user-1',
          canonicalUrl: 'https://example.com/$id',
          url: 'https://example.com/$id',
          title: title,
          content: '正文$id',
          clippedAt: now,
          createdAt: now,
          updatedAt: now,
        );
    await store.upsert(mk('a', '剪藏甲'));
    await store.upsert(mk('b', '剪藏乙'));
    expect(await store.searchFts('剪藏'), containsAll(['a', 'b']));

    await store.delete('a');
    expect(await store.searchFts('剪藏'), ['b']);

    await store.saveItems([mk('c', '剪藏丙')]);
    expect(await store.searchFts('剪藏'), ['c']);
  });

  test('migrates legacy JSON cache on first open', () async {
    final dir = await Directory.systemTemp.createTemp('weaveclip-migrate');
    final legacy = [_item('m1', '旧缓存文章', tags: ['迁移'])];
    // Write the legacy cache through the JSON store, as a real install would.
    await JsonLocalStore(directory: dir).saveItems(legacy);

    final store = await SqliteLocalStore.open(
      factory: databaseFactoryFfi,
      databasePath: dir.path,
      jsonFallback: JsonLocalStore(directory: dir),
    );

    final items = await store.loadItems();
    expect(items.length, 1);
    expect(items.first.id, 'm1');
    expect(items.first.title, '旧缓存文章');
    expect(items.first.tagIds, ['迁移']);

    // Second open must not re-import (table already populated).
    final reopened = await SqliteLocalStore.open(
      factory: databaseFactoryFfi,
      databasePath: dir.path,
      jsonFallback: JsonLocalStore(directory: dir),
    );
    expect((await reopened.loadItems()).length, 1);
  });

  test('sync base snapshot persists and is removed on delete', () async {
    final store = await openInMemory();
    final base = _item('b', '基准标题', tags: ['A']);
    await store.saveSyncBase(base);

    final loaded = await store.loadSyncBase('b');
    expect(loaded, isNotNull);
    expect(loaded!.title, '基准标题');
    expect(loaded.tagIds, ['A']);

    await store.deleteSyncBase('b');
    expect(await store.loadSyncBase('b'), isNull);
  });

  test('sync base survives reopen', () async {
    final dir = await Directory.systemTemp.createTemp('weaveclip-base');
    final store = await SqliteLocalStore.open(
      factory: databaseFactoryFfi,
      databasePath: dir.path,
    );
    await store.saveSyncBase(_item('b', '基准标题'));

    final reopened = await SqliteLocalStore.open(
      factory: databaseFactoryFfi,
      databasePath: dir.path,
    );
    final loaded = await reopened.loadSyncBase('b');
    expect(loaded, isNotNull);
    expect(loaded!.title, '基准标题');
  });
}
