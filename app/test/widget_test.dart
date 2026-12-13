import 'package:flutter_test/flutter_test.dart';
import 'package:weaveclip/core/utils/url_normalizer.dart';
import 'package:weaveclip/data/models/clip_item.dart';

void main() {
  test('URL tracking params are stripped on canonicalization', () {
    final canonical = UrlNormalizer.canonicalize(
      'https://example.com/article?utm_source=news&id=42#section',
    );
    expect(canonical, contains('id=42'));
    expect(canonical, isNot(contains('utm_source')));
  });

  test('ClipItem row serialization round-trips', () {
    final now = DateTime.now().toUtc();
    final item = ClipItem(
      id: 'item-1',
      userId: 'user-1',
      canonicalUrl: 'https://example.com/a',
      url: 'https://example.com/a?utm_source=x',
      title: 'Sample',
      clippedAt: now,
      createdAt: now,
      updatedAt: now,
    );
    final restored = ClipItem.fromRow(item.toRow());
    expect(restored.id, item.id);
    expect(restored.title, item.title);
    expect(restored.canonicalUrl, item.canonicalUrl);
  });
}
