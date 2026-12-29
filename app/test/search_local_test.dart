import 'package:flutter_test/flutter_test.dart';
import 'package:pickclip/data/local/local_store.dart';
import 'package:pickclip/data/models/clip_item.dart';
import 'package:pickclip/data/models/item_revision.dart';
import 'package:pickclip/data/repositories/item_repository.dart';

class _FakeLocalStore extends LocalStore {
  final Map<String, ClipItem> _rows = {};
  List<String> ftsIds = [];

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
  Future<List<String>> searchFts(String query, {int limit = 50}) async => ftsIds;
}

ClipItem _item(String id, String title, {String content = ''}) {
  final now = DateTime.now().toUtc();
  return ClipItem(
    id: id,
    userId: 'user-1',
    canonicalUrl: 'https://example.com/$id',
    url: 'https://example.com/$id',
    title: title,
    content: content,
    clippedAt: now,
    createdAt: now,
    updatedAt: now,
  );
}

void main() {
  test('searchLocal returns FTS-ranked items in index order', () async {
    final local = _FakeLocalStore()
      ..saveItems([
        _item('a', '文章甲'),
        _item('b', '文章乙'),
        _item('c', '无关'),
      ]);
    local.ftsIds = ['b', 'a'];
    final repo = ItemRepository(local: local);

    final results = await repo.searchLocal('文章');

    expect(results.map((e) => e.id), ['b', 'a']);
  });

  test('searchLocal falls back to in-memory scan when FTS empty', () async {
    final local = _FakeLocalStore()
      ..saveItems([
        _item('a', '剪藏文章', content: '正文关键词'),
        _item('b', '无关标题'),
      ]);
    final repo = ItemRepository(local: local);

    final results = await repo.searchLocal('剪藏');

    expect(results.map((e) => e.id), ['a']);
  });

  test('mergeFtsResults puts FTS hits first and dedupes', () {
    final fts = [_item('b', '乙'), _item('a', '甲')];
    final keyword = [_item('a', '甲'), _item('c', '丙')];

    final merged = ItemRepository.mergeFtsResults(fts, keyword);

    expect(merged.map((e) => e.id), ['b', 'a', 'c']);
  });

  test('mergeFtsResults drops duplicates inside either list and keeps FTS order',
      () {
    final fts = [
      _item('b', '乙'),
      _item('a', '甲'),
      _item('b', '乙'), // repeated inside FTS batch
    ];
    final keyword = [
      _item('a', '甲'), // overlap with FTS
      _item('c', '丙'),
      _item('c', '丙'), // repeated inside keyword batch
    ];

    final merged = ItemRepository.mergeFtsResults(fts, keyword);

    expect(merged.map((e) => e.id), ['b', 'a', 'c']);
  });

  test('mergeFtsResults replay on its own output keeps ids and length', () {
    final fts = [_item('b', '乙'), _item('a', '甲')];
    final keyword = [_item('a', '甲'), _item('c', '丙')];
    final first = ItemRepository.mergeFtsResults(fts, keyword);

    final replay = ItemRepository.mergeFtsResults(first, first);

    expect(replay.map((e) => e.id), first.map((e) => e.id));
    expect(replay.length, first.length);
  });

  ClipItem searchItem(
    String id,
    String title, {
    String? excerpt,
    String? content,
    List<String> tags = const [],
  }) {
    final now = DateTime.now().toUtc();
    return ClipItem(
      id: id,
      userId: 'user-1',
      canonicalUrl: 'https://example.com/$id',
      url: 'https://example.com/$id',
      title: title,
      excerpt: excerpt,
      content: content,
      tagIds: tags,
      clippedAt: now,
      createdAt: now,
      updatedAt: now,
    );
  }

  test('plain keyword fallback AND-matches whitespace tokens across fields',
      () {
    final repo = ItemRepository(local: _FakeLocalStore());
    final items = [
      searchItem('a', 'Flutter 实战指南', tags: ['AI']),
      searchItem('b', 'Dart 入门教程', content: '独立的正文段落'),
    ];

    expect(repo.search(items, 'flutter 实战').map((e) => e.id), ['a']);
    expect(repo.search(items, 'dart 入门').map((e) => e.id), ['b']);
    expect(repo.search(items, 'flutter dart'), isEmpty);
    // A token living in a different field (tag) still qualifies the row.
    expect(repo.search(items, 'flutter AI').map((e) => e.id), ['a']);
  });
}
