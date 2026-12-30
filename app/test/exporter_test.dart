import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:pickclip/data/models/clip_item.dart';
import 'package:pickclip/services/import_export/exporter.dart';

ClipItem _item({
  String title = '测试文章',
  String url = 'https://example.com/a',
  String? siteName = 'Example',
  String? author = '作者',
  String? excerpt = '摘要内容',
  String? content = '第一段正文。\n\n第二段正文。',
  List<String> tagIds = const ['AI'],
  List<String> collectionIds = const ['阅读清单'],
}) {
  final now = DateTime.utc(2026, 12, 15, 1, 0);
  return ClipItem(
    id: 'id-1',
    userId: 'user-1',
    canonicalUrl: url,
    url: url,
    title: title,
    siteName: siteName,
    author: author,
    excerpt: excerpt,
    content: content,
    tagIds: tagIds,
    collectionIds: collectionIds,
    clippedAt: now,
    createdAt: now,
    updatedAt: now,
  );
}

void main() {
  final exporter = Exporter();

  group('Exporter backup formats', () {
    test('JSON export preserves tags and collections', () {
      final decoded = jsonDecode(exporter.toJson([_item()])) as List<dynamic>;
      final restored = ClipItem.fromRow(
        Map<String, dynamic>.from(decoded.first as Map<String, dynamic>),
      );
      expect(restored.tagIds, ['AI']);
      expect(restored.collectionIds, ['阅读清单']);
    });

    test('CSV export includes a collections column', () {
      final csv = exporter.toCsv([_item()]);
      expect(csv, contains('collections'));
      expect(csv, contains('阅读清单'));
    });
  });

  group('Exporter HTML archive', () {
    test('renders title link, metadata, excerpt and body', () {
      final html = exporter.toHtml([_item()]);
      expect(html, contains('href="https://example.com/a"'));
      expect(html, contains('测试文章'));
      expect(html, contains('Example'));
      expect(html, contains('作者'));
      expect(html, contains('摘要内容'));
      expect(html, contains('第一段正文。'));
      expect(html, contains('第二段正文。'));
      expect(html, contains('标签：AI'));
      expect(html, contains('<!DOCTYPE html>'));
    });

    test('escapes HTML special characters in user content', () {
      final html = exporter.toHtml([
        _item(
          title: '<script>alert(1)</script>',
          excerpt: 'a & b <c>',
          content: 'x < y > z',
        ),
      ]);
      expect(html, isNot(contains('<script>alert(1)</script>')));
      expect(html, contains('&lt;script&gt;'));
      expect(html, contains('&amp;'));
      expect(html, contains('&lt;c&gt;'));
      expect(html, contains('&gt;'));
    });

    test('does not use javascript: URLs as href', () {
      final html = exporter.toHtml([
        _item(url: 'javascript:alert(1)'),
      ]);
      expect(html, isNot(contains('href="javascript:')));
      // Title still renders as plain text, no anchor tag.
      expect(html, contains('测试文章'));
      expect(html, isNot(contains('<a ')));
    });

    test('empty list still produces a valid document', () {
      final html = exporter.toHtml([]);
      expect(html, contains('<!DOCTYPE html>'));
      expect(html, contains('共 0 条'));
      expect(html, isNot(contains('<article>')));
    });

    test('splits body into paragraphs on blank lines', () {
      final html = exporter.toHtml([
        _item(content: '第一段\n\n第二段'),
      ]);
      expect(html, contains('<p>第一段</p>'));
      expect(html, contains('<p>第二段</p>'));
    });
  });
}
