/// Pure helpers for turning a text selection in the detail body into a
/// highlight quote + surrounding context.
///
/// The [SelectionArea] `onSelectionChanged` callback only exposes the
/// selected plain text (no offsets), so the context window is derived by
/// locating the quote inside the full content.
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
}
