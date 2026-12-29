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
  /// Each entry pairs a saved [quote] with an optional [color]. Quotes that
  /// are empty, whitespace-only, or not found verbatim in the body are
  /// skipped: their list entries still render normally, but the body text is
  /// not marked. Overlapping intervals keep the first accepted match.
  static List<HighlightMatch> locateMatches(
    String content,
    List<({String quote, String? color})> quotes,
  ) {
    final matches = <HighlightMatch>[];
    if (content.isEmpty) return matches;

    bool overlaps(int start, int end) {
      return matches.any((m) => start < m.end && end > m.start);
    }

    for (final entry in quotes) {
      final quote = entry.quote.trim();
      if (quote.isEmpty) continue;
      final start = content.indexOf(quote);
      if (start < 0) continue;
      final end = (start + quote.length).clamp(0, content.length);
      if (end <= start) continue;
      if (overlaps(start, end)) continue;
      matches.add(HighlightMatch(
        start: start,
        end: end,
        quote: quote,
        color: entry.color,
      ));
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
