import 'package:flutter_test/flutter_test.dart';
import 'package:pickclip/core/utils/url_normalizer.dart';

void main() {
  group('ensureScheme', () {
    test('prepends https to scheme-less host input', () {
      expect(UrlNormalizer.ensureScheme('example.com/article'),
          'https://example.com/article');
    });

    test('keeps explicit http / https schemes', () {
      expect(UrlNormalizer.ensureScheme('http://example.com/a'),
          'http://example.com/a');
      expect(UrlNormalizer.ensureScheme('https://example.com/b'),
          'https://example.com/b');
    });

    test('completes protocol-relative URLs with https', () {
      expect(UrlNormalizer.ensureScheme('//example.com/p'),
          'https://example.com/p');
    });
  });

  group('validateUrl', () {
    test('accepts scheme-less and explicit http(s) links', () {
      expect(UrlNormalizer.validateUrl('example.com/x'),
          'https://example.com/x');
      expect(UrlNormalizer.validateUrl('https://example.com/x'),
          'https://example.com/x');
    });

    test('rejects empty, mailto and javascript schemes', () {
      expect(UrlNormalizer.validateUrl(''), isNull);
      expect(UrlNormalizer.validateUrl('   '), isNull);
      expect(UrlNormalizer.validateUrl('mailto:a@example.com'), isNull);
      expect(UrlNormalizer.validateUrl('javascript:alert(1)'), isNull);
      expect(UrlNormalizer.validateUrl('file:///etc/passwd'), isNull);
    });
  });

  group('canonicalize', () {
    test('strips tracking params and fragment', () {
      expect(
        UrlNormalizer.canonicalize(
          'https://example.com/article?utm_source=wechat&id=42#section',
        ),
        'https://example.com/article?id=42',
      );
    });

    test('lowercases host and drops trailing slash', () {
      expect(UrlNormalizer.canonicalize('https://Example.COM/path/'),
          'https://example.com/path');
    });

    test('keeps non-tracking query parameters', () {
      expect(
        UrlNormalizer.canonicalize('https://example.com/search?q=hello&page=2'),
        'https://example.com/search?page=2&q=hello',
      );
    });

    test('sorts query parameters so reordered params share one canonical URL',
        () {
      final a = UrlNormalizer.canonicalize(
          'https://example.com/search?q=hello&page=2&sort=date');
      final b = UrlNormalizer.canonicalize(
          'https://example.com/search?sort=date&page=2&q=hello');
      expect(a, b);
      expect(a, 'https://example.com/search?page=2&q=hello&sort=date');
    });

    test('returns trimmed input when unparseable', () {
      expect(UrlNormalizer.canonicalize('not a url'), 'not a url');
    });
  });

  group('hostOf', () {
    test('returns lowercased host without www prefix', () {
      expect(UrlNormalizer.hostOf('https://www.News.example.com/a'),
          'news.example.com');
    });

    test('returns empty string for invalid input', () {
      expect(UrlNormalizer.hostOf('mailto:a@b.com'), '');
    });
  });
}
