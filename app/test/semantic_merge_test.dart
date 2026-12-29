import 'package:flutter_test/flutter_test.dart';
import 'package:pickclip/data/models/clip_item.dart';
import 'package:pickclip/data/remote/supabase_items_api.dart';
import 'package:pickclip/data/repositories/item_repository.dart';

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

  test('duplicate semantic id keeps the higher similarity record', () {
    final cache = [_item('a', 'A'), _item('b', 'B')];
    final keyword = <ClipItem>[];
    final semantic = [
      const SemanticMatch(itemId: 'a', similarity: 0.8), // lower arrives first
      const SemanticMatch(itemId: 'b', similarity: 0.85),
      const SemanticMatch(itemId: 'a', similarity: 0.9), // higher replaces
    ];

    final merged = ItemRepository.mergeSearchResults(keyword, semantic, cache);

    // Retained a = 0.9, ahead of b = 0.85. If the lower 0.8 had survived,
    // b would rank first instead.
    expect(merged.map((e) => e.id), ['a', 'b']);
  });

  test('equal similarity preserves input order among semantic-only hits', () {
    final cache = [_item('a', 'A'), _item('b', 'B')];
    final keyword = <ClipItem>[];
    final semantic = [
      const SemanticMatch(itemId: 'b', similarity: 0.7),
      const SemanticMatch(itemId: 'a', similarity: 0.7),
    ];

    final merged = ItemRepository.mergeSearchResults(keyword, semantic, cache);

    expect(merged.map((e) => e.id), ['b', 'a']);
  });

  test('a keyword-supported match keeps its keyword rank over semantic rank', () {
    final cache = [_item('a', 'A'), _item('b', 'B')];
    final keyword = [cache[0]];
    final semantic = [
      const SemanticMatch(itemId: 'a', similarity: 0.99),
      const SemanticMatch(itemId: 'b', similarity: 0.5),
    ];

    final merged = ItemRepository.mergeSearchResults(keyword, semantic, cache);

    // The overlap appears once, in the keyword batch position.
    expect(merged.map((e) => e.id), ['a', 'b']);
  });

  test('re-merging an already merged list adds no duplicates', () {
    final cache = [
      _item('a', 'A'),
      _item('b', 'B'),
      _item('c', 'C'),
    ];
    final keyword = [cache[0]];
    final semantic = [
      const SemanticMatch(itemId: 'c', similarity: 0.9),
      const SemanticMatch(itemId: 'b', similarity: 0.7),
    ];

    final first = ItemRepository.mergeSearchResults(keyword, semantic, cache);
    final replay = ItemRepository.mergeSearchResults(first, semantic, cache);

    expect(replay.map((e) => e.id), first.map((e) => e.id));
    expect(replay.length, first.length);
  });
}
