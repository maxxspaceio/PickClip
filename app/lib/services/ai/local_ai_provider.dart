import 'ai_provider.dart';
import 'ai_result.dart';

/// On-device small-model backend. Placeholder: a quantized local LLM plus a
/// local embedding model (llama.cpp / ONNX / TFLite) plugs in behind this
/// interface. Until local inference is available, [organize] returns an
/// extractive summary derived from the clipped text so an offline clip still
/// gets a readable excerpt; tags and category are left empty and the store
/// preserves any existing manual tags when that list is empty.
class LocalAiProvider implements AiProvider {
  const LocalAiProvider({this.maxSentences = 3, this.maxChars = 240});

  /// Maximum sentences kept by the offline extractive fallback.
  final int maxSentences;

  /// Hard character cap on the generated excerpt.
  final int maxChars;

  @override
  String get id => 'local';

  @override
  Future<AiOrganizeResult> organize({
    required String title,
    required String content,
    String? siteName,
  }) async {
    final summary = extractiveSummary(
      content,
      fallbackTitle: title,
      maxSentences: maxSentences,
      maxChars: maxChars,
    );
    return AiOrganizeResult(
      summary: summary,
      categoryPath: null,
      tags: const [],
    );
  }
}

/// Splits [text] into sentences, collapses whitespace and keeps the first
/// [maxSentences] sentences that fit within [maxChars]. This is the offline
/// fallback used when no local model can run inference; it never calls the
/// network and never throws on malformed text. Returns an empty string when
/// neither [text] nor [fallbackTitle] contains usable content.
String extractiveSummary(
  String text, {
  String? fallbackTitle,
  int maxSentences = 3,
  int maxChars = 240,
}) {
  var source = text.trim().replaceAll(RegExp(r'\s+'), ' ');
  if (source.isEmpty) {
    final title = fallbackTitle?.trim() ?? '';
    source = title.replaceAll(RegExp(r'\s+'), ' ');
  }
  if (source.isEmpty) return '';

  final sentences = _splitSentences(source);
  if (sentences.isEmpty) {
    return source.length <= maxChars
        ? source
        : source.substring(0, maxChars).trim();
  }

  final picked = <String>[];
  var length = 0;
  for (final sentence in sentences) {
    if (picked.length >= maxSentences) break;
    final sep = picked.isEmpty ? '' : _separator(picked.last, sentence);
    final addition = sentence.length + sep.length;
    if (length + addition > maxChars && picked.isNotEmpty) break;
    picked.add(sentence);
    length += addition;
  }

  final buffer = StringBuffer();
  for (var i = 0; i < picked.length; i++) {
    if (i > 0) buffer.write(_separator(picked[i - 1], picked[i]));
    buffer.write(picked[i]);
  }
  var summary = buffer.toString().trim();
  if (summary.length > maxChars) summary = summary.substring(0, maxChars).trim();
  return summary;
}

/// Inserts a space between sentences only at an ASCII-punctuation boundary;
/// CJK clauses are concatenated directly to preserve natural Chinese spacing.
String _separator(String previous, String next) {
  final last = previous.isEmpty ? '' : previous[previous.length - 1];
  final first = next.isEmpty ? '' : next[0];
  final asciiMark = last == '.' || last == '!' || last == '?';
  final nextAscii = RegExp(r'[A-Za-z]').hasMatch(first);
  return asciiMark && nextAscii ? ' ' : '';
}

/// Splits on sentence-ending punctuation while keeping the mark attached to
/// the preceding clause; punctuation itself is preserved for readability.
List<String> _splitSentences(String source) {
  final mark = RegExp(r'[.!?。！？]');
  final sentences = <String>[];
  var start = 0;
  for (final match in mark.allMatches(source)) {
    var clause = source.substring(start, match.end);
    clause = clause.replaceAll(RegExp(r'\s+([.!?。！？])'), r'$1').trim();
    if (clause.isNotEmpty) sentences.add(clause);
    start = match.end;
  }
  final tail = source.substring(start).trim();
  if (tail.isNotEmpty) sentences.add(tail);
  return sentences;
}
