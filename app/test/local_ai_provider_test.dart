import 'package:flutter_test/flutter_test.dart';
import 'package:pickclip/services/ai/local_ai_provider.dart';

void main() {
  test('keeps the first sentences and drops later ones', () async {
    const provider = LocalAiProvider(maxSentences: 3, maxChars: 240);
    final result = await provider.organize(
      title: '标题',
      content:
          'First sentence here. Second sentence here. Third sentence here. '
          'Fourth sentence here that must be omitted.',
    );

    expect(result.summary, 'First sentence here. Second sentence here. Third sentence here.');
    expect(result.summary.contains('Fourth'), isFalse);
    expect(result.tags, isEmpty);
    expect(result.categoryPath, isNull);
  });

  test('splits Chinese and English punctuation and collapses whitespace',
      () async {
    const provider = LocalAiProvider();
    final result = await provider.organize(
      title: '标题',
      content: '  第一段内容。\n\n第二段内容！第三段内容？第四段被截断。',
    );

    expect(result.summary, '第一段内容。第二段内容！第三段内容？');
    expect(result.summary.contains('第四段'), isFalse);
    expect(RegExp(r'\s{2,}').hasMatch(result.summary), isFalse);
  });

  test('falls back to the title when the content is blank', () async {
    const provider = LocalAiProvider();
    final result = await provider.organize(title: '  离线  收藏 标题 ', content: '   ');

    expect(result.summary, '离线 收藏 标题');
    expect(result.tags, isEmpty);
    expect(result.categoryPath, isNull);
  });

  test('returns an empty summary when both content and title are blank',
      () async {
    const provider = LocalAiProvider();
    final result = await provider.organize(title: '', content: '');

    expect(result.summary, isEmpty);
    expect(result.tags, isEmpty);
    expect(result.categoryPath, isNull);
    expect(result.isEmpty, isTrue);
  });

  test('caps a long punctuation-free body to maxChars', () async {
    const provider = LocalAiProvider(maxSentences: 3, maxChars: 40);
    final longBody = '无标点连续文本' * 30;
    final result = await provider.organize(title: '标题', content: longBody);

    expect(result.summary, isNotEmpty);
    expect(result.summary.length, lessThanOrEqualTo(40));
  });

  test('stops adding sentences once the character cap is reached', () async {
    const provider = LocalAiProvider(maxSentences: 10, maxChars: 30);
    final result = await provider.organize(
      title: '标题',
      content: '短句子一。短句子二。短句子三。短句子四。',
    );

    expect(result.summary.length, lessThanOrEqualTo(30));
    expect(result.summary, contains('短句子一。'));
  });

  test('provider exposes the stable local id', () {
    const provider = LocalAiProvider();
    expect(provider.id, 'local');
  });

  test('extractive helper returns empty for whitespace-only input', () {
    expect(extractiveSummary('   \n\t  '), isEmpty);
    expect(extractiveSummary('', fallbackTitle: '  '), isEmpty);
  });
}
