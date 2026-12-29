import 'package:flutter_test/flutter_test.dart';
import 'package:pickclip/features/detail/highlight_selection.dart';

void main() {
  group('HighlightSelection.fromSelection', () {
    test('returns trimmed quote and surrounding context', () {
      const content =
          '开头的背景文字，这是一段需要被选中的关键句子，后面还有更多内容。';
      final result = HighlightSelection.fromSelection(
        content: content,
        selectedText: '  这是一段需要被选中的关键句子  ',
      );
      expect(result, isNotNull);
      expect(result!.quote, '这是一段需要被选中的关键句子');
      expect(result.context, isNotNull);
      expect(result.context, contains('开头的背景文字'));
      expect(result.context, contains('后面还有更多内容'));
    });

    test('returns null for empty or whitespace-only selection', () {
      expect(
        HighlightSelection.fromSelection(content: '正文', selectedText: ''),
        isNull,
      );
      expect(
        HighlightSelection.fromSelection(content: '正文', selectedText: '   '),
        isNull,
      );
    });

    test('returns null when content is empty', () {
      expect(
        HighlightSelection.fromSelection(content: '', selectedText: 'x'),
        isNull,
      );
    });

    test('context is null when quote fills the whole content', () {
      const content = '只有这句话';
      final result = HighlightSelection.fromSelection(
        content: content,
        selectedText: '只有这句话',
      );
      expect(result, isNotNull);
      expect(result!.quote, '只有这句话');
      expect(result.context, isNull);
    });

    test('collapses whitespace runs in context', () {
      const content = '前文   多个空格\n换行  选中文字  后文';
      final result = HighlightSelection.fromSelection(
        content: content,
        selectedText: '选中文字',
      );
      expect(result, isNotNull);
      expect(result!.context, isNotNull);
      expect(result.context, isNot(contains(RegExp(r'\s{2,}'))));
    });

    test('handles quote not found in content gracefully', () {
      final result = HighlightSelection.fromSelection(
        content: '完全不同的正文',
        selectedText: '不在正文中的文字',
      );
      expect(result, isNotNull);
      expect(result!.quote, '不在正文中的文字');
      expect(result.context, isNull);
    });

    test('context window clamps at content boundaries', () {
      const content = '短文本选中';
      final result = HighlightSelection.fromSelection(
        content: content,
        selectedText: '选中',
        contextRadius: 80,
      );
      expect(result, isNotNull);
      expect(result!.context, isNotNull);
      expect(result.context, '短文本选中');
    });
  });

  group('HighlightSelection.scrollFraction', () {
    HighlightMatch matchAt(int start) =>
        HighlightMatch(start: start, end: start + 3, quote: 'abc');

    test('returns start over length within [0, 1]', () {
      expect(HighlightSelection.scrollFraction('abcdefghij', matchAt(3)),
          closeTo(0.3, 1e-9));
      expect(HighlightSelection.scrollFraction('abcdefghij', matchAt(0)), 0.0);
    });

    test('clamps a start beyond the content length to 1', () {
      expect(HighlightSelection.scrollFraction('abc', matchAt(10)), 1.0);
    });

    test('returns null for empty content', () {
      expect(HighlightSelection.scrollFraction('', matchAt(0)), isNull);
    });
  });
}
