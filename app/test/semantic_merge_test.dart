import 'package:flutter_test/flutter_test.dart';
import 'package:weaveclip/data/models/clip_item.dart';
import 'package:weaveclip/data/remote/supabase_items_api.dart';
import 'package:weaveclip/data/repositories/item_repository.dart';

ClipItem _item(String id, String title) {
  final now = DateTime.now().toUtc();
  return ClipItem(
    id: id,
    userId: 'user-1',
    canonicalUrl: 'https://example.com/$id',
    url: 'https://example.com/$id',
    title: title,
    clippedAt: now,
    createdAt: now,
    updatedAt: now,
  );
}

void main() {
  test('keyword hits keep order; semantic-only appended by similarity', () {
    final cache = [
      _item('a', '关键词文章'),
      _item('b', '语义命中一'),
      _item('c', '语义命中二'),
      _item('d', '无关文章'),
    ];
    final keyword = [cache[0]];
    final semantic = [
      const SemanticMatch(itemId: 'c', similarity: 0.9),
      const SemanticMatch(itemId: 'b', similarity: 0.7),
      const SemanticMatch(itemId: 'a', similarity: 0.8), // already keyword
      const SemanticMatch(itemId: 'x', similarity: 0.99), // not in cache
    ];

    final merged = ItemRepository.mergeSearchResults(keyword, semantic, cache);

    expect(merged.map((e) => e.id), ['a', 'c', 'b']);
  });

  test('duplicate semantic ids are dropped', () {
    final cache = [_item('a', 'A'), _item('b', 'B')];
    final keyword = <ClipItem>[];
    final semantic = [
      const SemanticMatch(itemId: 'a', similarity: 0.9),
      const SemanticMatch(itemId: 'a', similarity: 0.8),
      const SemanticMatch(itemId: 'b', similarity: 0.6),
    ];

    final merged = ItemRepository.mergeSearchResults(keyword, semantic, cache);

    expect(merged.map((e) => e.id), ['a', 'b']);
  });

  test('empty semantic list returns keyword unchanged', () {
    final cache = [_item('a', 'A')];
    final keyword = [cache[0]];

    final merged = ItemRepository.mergeSearchResults(keyword, [], cache);

    expect(merged.map((e) => e.id), ['a']);
  });
}
