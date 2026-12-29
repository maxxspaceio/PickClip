/// Case-insensitive, whitespace-tokenized matching shared by the tag and
/// collection list filters. Every whitespace-separated query token must appear
/// as a substring of the candidate; an empty or whitespace-only query matches
/// everything.
bool matchesAllTokens(String candidate, String query) {
  final tokens = query
      .trim()
      .toLowerCase()
      .split(RegExp(r'\s+'))
      .where((token) => token.isNotEmpty)
      .toList(growable: false);
  if (tokens.isEmpty) return true;
  final lower = candidate.toLowerCase();
  return tokens.every(lower.contains);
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
