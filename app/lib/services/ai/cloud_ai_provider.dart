import '../../core/env.dart';
import 'ai_provider.dart';
import 'ai_result.dart';

/// Cloud LLM backend. MVP wires the contract; the actual HTTP call to the
/// configured chat/completions endpoint is added in the next iteration.
class CloudAiProvider implements AiProvider {
  const CloudAiProvider();

  @override
  String get id => 'cloud';

  @override
  Future<AiOrganizeResult> organize({
    required String title,
    required String content,
    String? siteName,
  }) async {
    // TODO: POST to Env.cloudAiBaseUrl with a JSON-schema constrained prompt
    // returning { summary, category_path, tags[] }. Keep this fallback so the
    // app remains usable without a configured API key.
    if (Env.cloudAiApiKey.isEmpty) return AiOrganizeResult.empty();
    return AiOrganizeResult.empty();
  }
}
