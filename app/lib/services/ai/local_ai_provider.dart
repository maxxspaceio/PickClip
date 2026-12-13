import 'ai_provider.dart';
import 'ai_result.dart';

/// On-device small-model backend. Placeholder: a quantized local LLM + local
/// embedding model (llama.cpp / ONNX / TFLite) plugs in behind this interface.
class LocalAiProvider implements AiProvider {
  const LocalAiProvider();

  @override
  String get id => 'local';

  @override
  Future<AiOrganizeResult> organize({
    required String title,
    required String content,
    String? siteName,
  }) async {
    // TODO: run local inference; fallback to extractive summary if unavailable.
    return AiOrganizeResult.empty();
  }
}
