/// Structured output returned by an AI provider for one clipped item.
class AiOrganizeResult {
  const AiOrganizeResult({
    required this.summary,
    required this.categoryPath,
    required this.tags,
  });

  final String summary;
  final String? categoryPath;
  final List<String> tags;

  factory AiOrganizeResult.empty() =>
      const AiOrganizeResult(summary: '', categoryPath: null, tags: []);

  bool get isEmpty => summary.isEmpty && tags.isEmpty && categoryPath == null;
}
