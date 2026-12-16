import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:weaveclip/data/models/clip_item.dart';
import 'package:weaveclip/services/import_export/exporter.dart';

ClipItem _item({
  String title = '测试文章',
  String url = 'https://example.com/a',
  String? siteName = 'Example',
  String? author = '作者',
  String? excerpt = '摘要内容',
  String? content = '第一段正文。\n\n第二段正文。',
  List<String> tagIds = const ['AI'],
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
    clippedAt: now,
    createdAt: now,
    updatedAt: now,
  );
}

Future<Uint8List> _loadFont() async {
  final file = File('assets/fonts/NotoSansSC-Regular.ttf');
  return file.readAsBytes();
}

void main() {
  final exporter = Exporter();

  group('Exporter PDF', () {
    test('produces a valid PDF with CJK font', () async {
      final font = await _loadFont();
      final bytes = await exporter.toPdfBytes([_item()], fontBytes: font);
      expect(bytes, isNotEmpty);
      final head = String.fromCharCodes(bytes.sublist(0, 5));
      expect(head, '%PDF-');
      final tail = String.fromCharCodes(bytes.sublist(bytes.length - 6));
      expect(tail, contains('%%EOF'));
      // At least one page object.
      final text = String.fromCharCodes(bytes);
      expect(RegExp(r'/Type\s*/Page').hasMatch(text), isTrue);
    });

    test('empty list still produces a valid PDF', () async {
      final font = await _loadFont();
      final bytes = await exporter.toPdfBytes([], fontBytes: font);
      expect(bytes, isNotEmpty);
      expect(String.fromCharCodes(bytes.sublist(0, 5)), '%PDF-');
      expect(String.fromCharCodes(bytes.sublist(bytes.length - 6)), contains('%%EOF'));
    });

    test('Latin-only content works without a CJK font', () async {
      final bytes = await exporter.toPdfBytes([
        _item(
          title: 'Hello World',
          url: 'https://example.com',
          siteName: 'Example',
          author: 'Tester',
          excerpt: 'Summary',
          content: 'First paragraph.\n\nSecond paragraph.',
          tagIds: const ['tag'],
        ),
      ]);
      expect(bytes, isNotEmpty);
      expect(String.fromCharCodes(bytes.sublist(0, 5)), '%PDF-');
      expect(String.fromCharCodes(bytes.sublist(bytes.length - 6)), contains('%%EOF'));
    });

    test('multiple items produce a valid multi-page document', () async {
      final font = await _loadFont();
      final items = List.generate(
        5,
        (i) => _item(title: '文章 $i', url: 'https://example.com/$i'),
      );
      final bytes = await exporter.toPdfBytes(items, fontBytes: font);
      expect(bytes, isNotEmpty);
      final text = String.fromCharCodes(bytes);
      expect(RegExp(r'/Type\s*/Page').hasMatch(text), isTrue);
      expect(String.fromCharCodes(bytes.sublist(bytes.length - 6)), contains('%%EOF'));
    });
  });
}
