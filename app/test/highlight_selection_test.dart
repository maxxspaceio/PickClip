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

  group('HighlightSelection occurrence matching', () {
    const content = '重复出现的词 中段 重复出现的词 尾段 重复出现的词';

    HighlightMatch match(String quote, int occurrence) =>
        HighlightSelection.locateMatches(content, [
          (quote: quote, color: 'yellow', occurrence: occurrence),
        ]).single;

    test('default occurrence marks the first repeated match', () {
      final matches = HighlightSelection.locateMatches(content, const [
        (quote: '重复出现的词', color: 'yellow', occurrence: null),
      ]);
      expect(matches.length, 1);
      expect(matches.first.start, content.indexOf('重复出现的词'));
    });

    test('selects the second occurrence when occurrence = 2', () {
      final m = match('重复出现的词', 2);
      final second = content.indexOf('重复出现的词',
          content.indexOf('重复出现的词') + '重复出现的词'.length);
      expect(m.start, second);
    });

    test('selects the third occurrence when occurrence = 3', () {
      final m = match('重复出现的词', 3);
      expect(m.start, content.lastIndexOf('重复出现的词'));
    });

    test('occurrence beyond the available count skips the quote', () {
      final matches = HighlightSelection.locateMatches(content, const [
        (quote: '重复出现的词', color: 'blue', occurrence: 9),
      ]);
      expect(matches, isEmpty);
    });

    test('two highlights on the same repeated quote keep both occurrences',
        () {
      final matches = HighlightSelection.locateMatches(content, const [
        (quote: '重复出现的词', color: 'yellow', occurrence: 2),
        (quote: '重复出现的词', color: 'blue', occurrence: 3),
      ]);
      expect(matches.length, 2);
      expect(matches.first.start < matches.last.start, isTrue);
    });

    test('countOccurrences counts non-overlapping repeated matches', () {
      expect(
        HighlightSelection.countOccurrences(content, '重复出现的词'),
        3,
      );
      expect(HighlightSelection.countOccurrences(content, '缺失'), 0);
      expect(HighlightSelection.countOccurrences('', '词'), 0);
    });

    test('occurrenceOf returns the 1-based index of the selection', () {
      const content = '猫 狗 猫 鸟 猫';
      expect(HighlightSelection.occurrenceOf(content, '猫'), 3);
      expect(HighlightSelection.occurrenceOf(content, '狗'), 1);
      expect(HighlightSelection.occurrenceOf(content, '缺失'), 1);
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

  group('HighlightSelection paragraph positioning', () {
    HighlightMatch m(int start, int end) =>
        HighlightMatch(start: start, end: end, quote: 'x');

    test('paragraphIndexOf locates the paragraph holding the match', () {
      const content = 'aaa\nbbbbbb\ncccccc';
      expect(HighlightSelection.paragraphIndexOf(content, m(0, 3)), 0);
      expect(HighlightSelection.paragraphIndexOf(content, m(4, 7)), 1);
      expect(HighlightSelection.paragraphIndexOf(content, m(14, 17)), 2);
    });

    test('paragraphFraction is the midpoint share within the paragraph', () {
      const content = 'abcdefghij';
      expect(HighlightSelection.paragraphFraction(content, m(3, 6)),
          closeTo(0.45, 1e-9));
      expect(HighlightSelection.paragraphFraction('', m(0, 3)), isNull);
    });

    test('paragraphScrollFraction spreads position across paragraphs', () {
      const content = 'para0\npara1\npara2';
      // Match centered in paragraph 1: within ≈ 0.5 → (1 + 0.5) / 3 = 0.5.
      final match = m(7, 10);
      final fraction =
          HighlightSelection.paragraphScrollFraction(content, match);
      expect(fraction, isNotNull);
      expect(fraction, closeTo(0.5, 1e-9));
      expect(HighlightSelection.paragraphScrollFraction('', match), isNull);
    });
  });
}
