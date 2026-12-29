/// Pure helpers for turning a text selection in the detail body into a
/// highlight quote + surrounding context, and for relocating saved quotes
/// back onto the rendered body (interval matching + text segmentation).
///
/// The [SelectionArea] `onSelectionChanged` callback only exposes the
/// selected plain text (no offsets), so the context window is derived by
/// locating the quote inside the full content.
library;

/// A located highlight interval inside the body text `[start, end)`.
class HighlightMatch {
  const HighlightMatch({
    required this.start,
    required this.end,
    required this.quote,
    this.color,
  });

  final int start;
  final int end;
  final String quote;
  final String? color;

  @override
  String toString() => 'HighlightMatch($start, $end, $quote, $color)';
}

/// A body segment rendered either as plain text or as a highlighted span.
///
/// [match] is null for ordinary plain segments; non-null for the substring
/// that should carry the highlight background.
class TextSegment {
  const TextSegment({required this.text, this.match});

  final String text;
  final HighlightMatch? match;
}

class HighlightSelection {
  const HighlightSelection._();

  /// Extracts a trimmed quote and an optional surrounding context snippet
  /// from [content] and the selected [selectedText].
  ///
  /// Returns `null` when the selection is empty or only whitespace.
  /// [contextRadius] is the number of characters kept on each side of the
  /// quote; whitespace runs are collapsed to a single space.
  static ({String quote, String? context})? fromSelection({
    required String content,
    required String selectedText,
    int contextRadius = 80,
  }) {
    final quote = selectedText.trim();
    if (quote.isEmpty || content.isEmpty) return null;

    String? context;
    final idx = content.indexOf(quote);
    if (idx >= 0) {
      final start = (idx - contextRadius).clamp(0, content.length);
      final end = (idx + quote.length + contextRadius).clamp(0, content.length);
      final window = content
          .substring(start, end)
          .replaceAll(RegExp(r'\s+'), ' ')
          .trim();
      // Only keep context when it actually adds surrounding text.
      if (window.isNotEmpty && window != quote) {
        context = window;
      }
    }
    return (quote: quote, context: context);
  }

  /// Locates non-overlapping highlight intervals inside [content].
  ///
  /// Each entry pairs a saved [quote] with an optional [color] and an optional
  /// [occurrence] (1-based) selecting which repeated match to keep. Quotes
  /// that are empty, whitespace-only, not found verbatim in the body, or whose
  /// requested occurrence does not exist are skipped: their list entries still
  /// render normally, but the body text is not marked. Overlapping intervals
  /// keep the first accepted match; an interval lying before the current
  /// cursor (already covered by an earlier match) is skipped defensively.
  static List<HighlightMatch> locateMatches(
    String content,
    List<({String quote, String? color, int? occurrence})> quotes,
  ) {
    final matches = <HighlightMatch>[];
    if (content.isEmpty) return matches;

    var cursor = 0;

    bool overlaps(int start, int end) {
      return matches.any((m) => start < m.end && end > m.start);
    }

    for (final entry in quotes) {
      final quote = entry.quote.trim();
      if (quote.isEmpty || quote.length > content.length) continue;
      final trimmedQuote = quote;

      // Resolve the requested occurrence (1-based). Defaults to the first
      // match when [occurrence] is null, <= 0, or beyond the available count.
      final occurrence = entry.occurrence ?? 1;
      var start = -1;
      var scanned = 0;
      while (true) {
        final hit = content.indexOf(trimmedQuote, start + 1);
        if (hit < 0) break;
        scanned++;
        if (scanned == occurrence) {
          start = hit;
          break;
        }
        start = hit;
      }
      // Requested occurrence does not exist in the body: skip this quote.
      if (scanned < occurrence || start < 0) continue;

      final end = (start + quote.length).clamp(0, content.length);
      if (end <= start) continue;
      if (start < cursor || overlaps(start, end)) continue;
      matches.add(HighlightMatch(
        start: start,
        end: end,
        quote: quote,
        color: entry.color,
      ));
      cursor = end;
    }
    return matches;
  }

  /// Fractional position in `[0, 1]` of a located [match] inside the body
  /// text, used to derive a scroll target. Returns null when [content] is
  /// empty so callers can fall back instead of computing a hard offset.
  static double? scrollFraction(String content, HighlightMatch match) {
    final length = content.length;
    if (length == 0) return null;
    final fraction = match.start / length;
    return fraction.clamp(0.0, 1.0).toDouble();
  }

  /// Splits [content] into paragraphs on line breaks (`\r\n`, `\r`, `\n`);
  /// blank lines are retained so paragraph indices stay aligned with the
  /// source layout.
  static List<String> _paragraphs(String content) =>
      content.split(RegExp(r'\r\n|\r|\n'));

  /// 0-based index of the paragraph containing [match.start]. Returns 0 for
  /// empty content; a match past the end clamps to the last paragraph.
  static int paragraphIndexOf(String content, HighlightMatch match) {
    final paragraphs = _paragraphs(content);
    if (paragraphs.isEmpty) return 0;
    var offset = 0;
    for (var i = 0; i < paragraphs.length; i++) {
      final para = paragraphs[i];
      final paraEnd = offset + para.length;
      if (match.start <= paraEnd) return i;
      offset = paraEnd + 1; // one newline separator between paragraphs
    }
    return paragraphs.length - 1;
  }

  /// Fraction of the match's midpoint inside its own paragraph, in `[0, 1]`.
  /// Returns null when [content] is empty or the containing paragraph has
  /// zero length, so callers can fall back to a whole-body fraction.
  static double? paragraphFraction(String content, HighlightMatch match) {
    final paragraphs = _paragraphs(content);
    if (content.isEmpty || paragraphs.isEmpty) return null;
    final index = paragraphIndexOf(content, match);
    final para = paragraphs[index];
    if (para.isEmpty) return null;

    var offset = 0;
    for (var i = 0; i < index; i++) {
      offset += paragraphs[i].length + 1;
    }
    final localStart = (match.start - offset).clamp(0, para.length);
    final localEnd = (match.end - offset).clamp(0, para.length);
    final midpoint = (localStart + localEnd) / 2;
    return (midpoint / para.length).clamp(0.0, 1.0).toDouble();
  }

  /// Paragraph-proportional scroll fraction in `[0, 1]`: the highlight's
  /// paragraph index plus its within-paragraph midpoint position, divided by
  /// the total paragraph count. Unlike [scrollFraction] (character position
  /// over the whole body), this anchors the jump to the paragraph the
  /// highlight belongs to. Returns null when [content] is empty.
  static double? paragraphScrollFraction(
      String content, HighlightMatch match) {
    final paragraphs = _paragraphs(content);
    if (content.isEmpty || paragraphs.isEmpty) return null;
    final index = paragraphIndexOf(content, match);
    final within = paragraphFraction(content, match) ?? 0.0;
    return ((index + within) / paragraphs.length)
        .clamp(0.0, 1.0)
        .toDouble();
  }

  /// Number of non-overlapping occurrences of [quote] inside [content].
  /// Empty or whitespace-only quotes return 0; matches advance past the prior
  /// hit so a repeated pattern that overlaps itself still counts each use.
  static int countOccurrences(String content, String quote) {
    final trimmed = quote.trim();
    if (content.isEmpty || trimmed.isEmpty || trimmed.length > content.length) {
      return 0;
    }
    var count = 0;
    var cursor = 0;
    while (true) {
      final hit = content.indexOf(trimmed, cursor);
      if (hit < 0) break;
      count++;
      cursor = hit + trimmed.length;
    }
    return count;
  }

  /// 1-based occurrence of the selected [selectedText] in [content], computed
  /// from the first verbatim position. Returns 1 when the quote appears once,
  /// cannot be located, or would map to the first occurrence.
  static int occurrenceOf(String content, String selectedText) {
    final quote = selectedText.trim();
    if (content.isEmpty || quote.isEmpty) return 1;
    final first = content.indexOf(quote);
    if (first < 0) return 1;
    var occurrence = 1;
    var cursor = first + quote.length;
    while (true) {
      final hit = content.indexOf(quote, cursor);
      if (hit < 0) break;
      occurrence++;
      cursor = hit + quote.length;
    }
    return occurrence;
  }

  /// Splits [content] into ordered plain / highlighted [TextSegment]s ready
  /// for a `Text.rich` widget. Matches are sorted by start position; any
  /// interval outside the body bounds is clamped defensively.
  static List<TextSegment> buildSegments(
    String content,
    List<HighlightMatch> matches,
  ) {
    final segments = <TextSegment>[];
    if (content.isEmpty) return segments;

    final ordered = [...matches]..sort((a, b) => a.start.compareTo(b.start));
    var cursor = 0;

    void addPlain(int from, int to) {
      if (to > from) segments.add(TextSegment(text: content.substring(from, to)));
    }

    for (final match in ordered) {
      final start = match.start.clamp(0, content.length);
      final end = match.end.clamp(0, content.length);
      if (end <= start || start < cursor) continue;
      addPlain(cursor, start);
      segments.add(TextSegment(
        text: content.substring(start, end),
        match: match,
      ));
      cursor = end;
    }
    addPlain(cursor, content.length);
    return segments;
  }
}
