import 'package:flutter_test/flutter_test.dart';
import 'package:pickclip/features/detail/reader_layout.dart';

void main() {
  group('ReaderLayout.split', () {
    test('splits blank-line separated paragraphs and drops empty blocks', () {
      const content = '第一段正文。\n\n  第二段正文。\n\n\n第三段正文。\n\n';

      final paragraphs = ReaderLayout.split(content);

      expect(paragraphs.map((p) => p.text), [
        '第一段正文。',
        '第二段正文。',
        '第三段正文。',
      ]);
    });

    test('falls back to single line breaks when there is no blank line', () {
      const content = '第一行。\n第二行。\n第三行。';

      final paragraphs = ReaderLayout.split(content);

      expect(paragraphs.map((p) => p.text), ['第一行。', '第二行。', '第三行。']);
    });

    test('returns empty list for blank or whitespace-only content', () {
      expect(ReaderLayout.split(''), isEmpty);
      expect(ReaderLayout.split('   \n\t  \n '), isEmpty);
    });

    test('normalizes Windows CRLF blank-line separators', () {
      const content = '第一段。\r\n\r\n第二段。';

      final paragraphs = ReaderLayout.split(content);

      expect(paragraphs.map((p) => p.text), ['第一段。', '第二段。']);
    });

    test('normalizes lone Mac CR separators in a no-blank-line body', () {
      const content = '第一行。\r第二行。';

      final paragraphs = ReaderLayout.split(content);

      expect(paragraphs.map((p) => p.text), ['第一行。', '第二行。']);
    });

    test('keeps internal whitespace and records leading trim offset', () {
      const content = '   标题  内 容。\n\n下一段。';

      final paragraphs = ReaderLayout.split(content);
      expect(paragraphs.first.text, '标题  内 容。');
      expect(paragraphs.first.textStart, 3);
      expect(
        content.substring(paragraphs.first.textStart,
            paragraphs.first.textStart + paragraphs.first.text.length),
        paragraphs.first.text,
      );
    });

    test('keeps repeated CJK and punctuation intact per paragraph', () {
      const content = '第一段：你好，世界。\n\n第二段：持续开发批次。';

      final paragraphs = ReaderLayout.split(content);

      expect(paragraphs, hasLength(2));
      expect(paragraphs[1].text, '第二段：持续开发批次。');
      expect(paragraphs[1].blockStart, greaterThan(paragraphs[0].blockStart));
    });

    test('a single paragraph reports one block covering the whole text', () {
      const content = '只有一段正文，没有换行。';

      final paragraphs = ReaderLayout.split(content);

      expect(paragraphs, hasLength(1));
      expect(paragraphs.first.blockStart, 0);
      expect(paragraphs.first.blockEnd, content.length);
      expect(paragraphs.first.lead, 0);
    });
  });
}
