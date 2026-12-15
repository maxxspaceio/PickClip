import 'package:flutter_test/flutter_test.dart';
import 'package:weaveclip/data/local/local_store.dart';
import 'package:weaveclip/data/models/clip_item.dart';
import 'package:weaveclip/data/models/item_revision.dart';
import 'package:weaveclip/data/repositories/item_repository.dart';

class _FakeLocalStore implements LocalStore {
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
}
