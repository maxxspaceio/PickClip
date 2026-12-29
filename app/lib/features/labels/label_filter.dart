/// Lowercases and collapses runs of whitespace to a single space so labels
/// with irregular spacing match a query regardless of extra spaces.
String _normalizeLabel(String value) =>
    value.toLowerCase().trim().replaceAll(RegExp(r'\s+'), ' ');

/// Case-insensitive, whitespace-tokenized matching shared by the tag and
/// collection list filters. Every whitespace-separated query token must appear
/// as a substring of the candidate; an empty or whitespace-only query matches
/// everything. Internal whitespace in both sides is collapsed before matching.
bool matchesAllTokens(String candidate, String query) {
  final tokens = _normalizeLabel(query)
      .split(' ')
      .where((token) => token.isNotEmpty)
      .toList(growable: false);
  if (tokens.isEmpty) return true;
  final normalized = _normalizeLabel(candidate);
  return tokens.every(normalized.contains);
}

/// Filters a label→count map by name using [matchesAllTokens]. Matching
/// entries keep their original count verbatim so the filtered list never
/// drifts from the source counts; an empty query returns the input unchanged.
Map<String, int> filterLabelCounts(Map<String, int> counts, String query) {
  final filtered = <String, int>{};
  for (final entry in counts.entries) {
    if (matchesAllTokens(entry.key, query)) {
      filtered[entry.key] = entry.value;
    }
  }
  return filtered;
}

/// Shared ordering for label counts: frequency descending, then label name
/// ascending case-insensitively, so equal-count labels do not shuffle between
/// reloads. Used by both the tags and collections lists to keep their sort
/// order consistent with the store's own count ordering.
List<MapEntry<String, int>> sortLabelCounts(
  Iterable<MapEntry<String, int>> entries,
) {
  return entries.toList()..sort((a, b) {
    final byCount = b.value.compareTo(a.value);
    if (byCount != 0) return byCount;
    return a.key.toLowerCase().compareTo(b.key.toLowerCase());
  });
}
