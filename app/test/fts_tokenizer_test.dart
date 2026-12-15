import 'package:flutter_test/flutter_test.dart';
import 'package:weaveclip/data/local/fts_tokenizer.dart';

void main() {
  group('FtsTokenizer.indexTokens', () {
    test('CJK run emits unigrams and bigrams', () {
      final tokens = FtsTokenizer.indexTokens('剪藏测试');
      expect(tokens, containsAll(['剪', '剪藏', '藏', '藏测', '测']));
    });

    test('Latin words are lowercased whole words', () {
      final tokens = FtsTokenizer.indexTokens('Arsenal FC 2026');
      expect(tokens, ['arsenal', 'fc', '2026']);
    });

    test('CJK runs break on punctuation', () {
      final tokens = FtsTokenizer.indexTokens('足球，比赛');
      // Two separate runs: 足球 and 比赛; no cross-run bigram 球比.
      expect(tokens, containsAll(['足', '足球', '球', '比', '比赛', '赛']));
      expect(tokens, isNot(contains('球比')));
    });
  });

  group('FtsTokenizer.queryTokens', () {
    test('single CJK char uses unigram', () {
      expect(FtsTokenizer.queryTokens('剪'), ['剪']);
    });

    test('multi-char CJK query uses bigrams only', () {
      expect(FtsTokenizer.queryTokens('足球比赛'), ['足球', '球比', '比赛']);
    });

    test('Latin query keeps whole words', () {
      expect(FtsTokenizer.queryTokens('AI 剪藏'), ['ai', '剪藏']);
    });
  });

  group('FtsTokenizer.matchExpression', () {
    test('joins quoted tokens with AND', () {
      expect(FtsTokenizer.matchExpression('剪藏'), '"剪藏"');
      expect(FtsTokenizer.matchExpression('足球比赛'), '"足球" AND "球比" AND "比赛"');
    });

    test('empty query returns null', () {
      expect(FtsTokenizer.matchExpression('   '), isNull);
    });
  });
}
