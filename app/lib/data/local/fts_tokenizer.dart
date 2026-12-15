/// CJK-aware tokenizer for the local FTS5 index.
///
/// FTS5's default unicode61 tokenizer treats each CJK character as a separate
/// token, so phrase queries over Chinese text do not match reliably. We
/// pre-tokenize instead: Latin/digit runs become whole words; contiguous CJK
/// runs emit unigrams and bigrams for substring recall. Query tokens use
/// bigrams (a single CJK char uses its unigram) and are joined with AND so
/// every term must appear.
class FtsTokenizer {
  FtsTokenizer._();

  /// Matches a contiguous Latin/digit word or a contiguous CJK run; any
  /// punctuation or whitespace acts as a separator that breaks a CJK run.
  static final _segment = RegExp(r'[a-z0-9]+|[\u4e00-\u9fff]+', caseSensitive: false);
  static final _cjk = RegExp(r'[\u4e00-\u9fff]');

  /// Tokens written into the FTS index for a piece of text.
  static List<String> indexTokens(String text) => _tokenize(text, query: false);

  /// Tokens used to build a MATCH expression for a user query.
  static List<String> queryTokens(String text) => _tokenize(text, query: true);

  static List<String> _tokenize(String text, {required bool query}) {
    final out = <String>[];
    for (final m in _segment.allMatches(text)) {
      final s = m.group(0)!;
      if (_cjk.hasMatch(s)) {
        final chars = s.split('');
        if (query) {
          if (chars.length == 1) {
            out.add(chars[0]);
          } else {
            for (var i = 0; i + 1 < chars.length; i++) {
              out.add(chars[i] + chars[i + 1]);
            }
          }
        } else {
          for (var i = 0; i < chars.length; i++) {
            out.add(chars[i]);
            if (i + 1 < chars.length) out.add(chars[i] + chars[i + 1]);
          }
        }
      } else {
        out.add(s.toLowerCase());
      }
    }
    return out;
  }

  /// Builds a safe FTS5 MATCH expression (AND of quoted tokens). Returns null
  /// when the query has no searchable tokens.
  static String? matchExpression(String query) {
    final tokens = queryTokens(query);
    if (tokens.isEmpty) return null;
    return tokens.map((t) => '"$t"').join(' AND ');
  }
}
