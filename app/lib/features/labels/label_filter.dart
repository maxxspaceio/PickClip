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
