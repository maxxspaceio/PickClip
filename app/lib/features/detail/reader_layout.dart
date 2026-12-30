/// Pure helpers that split the clipped body into readable paragraphs for the
/// reader layout. Kept free of widget state so the splitting rules can be unit
/// tested independently of the detail page.
library;

/// Reader scroll-position rules. The widget layer owns the scroll controller;
/// these functions keep clamping and the back-to-top threshold testable.
class ReaderScrollProgress {
  const ReaderScrollProgress._();

  /// Threshold at which the back-to-top action becomes useful.
  static const double showBackToTopThreshold = 0.08;

  /// Returns a 0–1 progress fraction. Non-scrollable, zero-extent and invalid
  /// layouts report zero instead of producing NaN or an out-of-range value.
  static double fraction({
    required double pixels,
    required double maxScrollExtent,
  }) {
    if (!pixels.isFinite ||
        !maxScrollExtent.isFinite ||
        maxScrollExtent <= 0) {
      return 0;
    }
    final fraction = pixels / maxScrollExtent;
    return fraction.clamp(0.0, 1.0).toDouble();
  }

  /// Whether the reader has scrolled far enough to show a back-to-top action.
  static bool shouldShowBackToTop(double fraction) =>
      fraction > showBackToTopThreshold;
}

/// One rendered paragraph in the reader body.
///
/// [text] is the trimmed display copy; [blockStart]/[blockEnd] delimit the
/// raw block it came from in the normalized source, and [lead] is the count of
/// leading whitespace trimmed off that block. Together these let caller code
/// map global highlight intervals back onto local paragraph offsets.
class ReaderParagraph {
  const ReaderParagraph({
    required this.text,
    required this.blockStart,
    required this.blockEnd,
    required this.lead,
  });

  /// Trimmed paragraph text ready for layout.
  final String text;

  /// Offset of the raw block start in the normalized source.
  final int blockStart;

  /// Offset immediately after the raw block in the normalized source.
  final int blockEnd;

  /// Leading whitespace characters removed from the raw block.
  final int lead;

  /// Offset of the trimmed paragraph's first character in normalized source.
  int get textStart => blockStart + lead;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is ReaderParagraph &&
          text == other.text &&
          blockStart == other.blockStart &&
          blockEnd == other.blockEnd &&
          lead == other.lead;

  @override
  int get hashCode =>
      Object.hash(text, blockStart, blockEnd, lead);
}

class ReaderLayout {
  const ReaderLayout._();

  /// Splits [content] into ordered non-empty paragraphs.
  ///
  /// Blocks are split on blank lines first (`\n\s*\n`); when the body has no
  /// blank line, a single line break is used instead. Each block is trimmed
  /// and whitespace-only blocks are dropped. Windows/Mac line endings are
  /// normalized to `\n` before splitting. Returns an empty list for blank or
  /// whitespace-only content.
  static List<ReaderParagraph> split(String content) {
    final normalized = content.replaceAll(RegExp(r'\r\n|\r'), '\n');
    if (normalized.trim().isEmpty) return const <ReaderParagraph>[];

    final hasBlank = RegExp(r'\n\s*\n').hasMatch(normalized);
    final separator = hasBlank ? RegExp(r'\n\s*\n') : RegExp(r'\n');

    final blocks = <({int start, String raw})>[];
    var offset = 0;
    for (final match in separator.allMatches(normalized)) {
      blocks.add((
        start: offset,
        raw: normalized.substring(offset, match.start),
      ));
      offset = match.end;
    }
    blocks.add((start: offset, raw: normalized.substring(offset)));

    final result = <ReaderParagraph>[];
    for (final block in blocks) {
      final raw = block.raw;
      final trimmed = raw.trim();
      if (trimmed.isEmpty) continue;
      final leadMatch = RegExp(r'\S').firstMatch(raw);
      final lead = leadMatch == null ? 0 : leadMatch.start;
      result.add(ReaderParagraph(
        text: trimmed,
        blockStart: block.start,
        blockEnd: block.start + raw.length,
        lead: lead,
      ));
    }
    return result;
  }

  /// Plain-text flatten of [content]: the rendered paragraphs joined with a
  /// blank line between them, matching the reader's paragraph layout. Returns
  /// an empty string for blank or whitespace-only content.
  static String plainText(String content) {
    final paragraphs = split(content);
    if (paragraphs.isEmpty) return '';
    return paragraphs.map((p) => p.text).join('\n\n');
  }
}
