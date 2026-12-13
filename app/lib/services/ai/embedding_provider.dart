import 'dart:convert';

import '../../core/env.dart';
import 'ai_http_transport.dart';

/// Produces a dense vector for a piece of text, used for semantic search.
/// Cloud and on-device local models implement the same contract.
abstract class EmbeddingProvider {
  /// Stable provider id persisted in settings.
  String get id;

  /// Returns the embedding vector; empty list when unavailable (no key,
  /// network error, malformed response) so search degrades to keywords.
  Future<List<double>> embed(String text);
}

/// Cloud embedding backend. Calls an OpenAI-compatible `/embeddings` endpoint
/// (豆包 Ark, OpenAI, etc.) and parses `data[0].embedding`.
class CloudEmbeddingProvider implements EmbeddingProvider {
  const CloudEmbeddingProvider({
    this.apiKey,
    this.baseUrl,
    this.model,
    this.transport = const DartIoAiHttpTransport(),
  });

  /// Override for tests; falls back to [Env] when null.
  final String? apiKey;
  final String? baseUrl;
  final String? model;
  final AiHttpTransport transport;

  @override
  String get id => 'cloud';

  String get _key {
    final explicit = apiKey ?? Env.cloudEmbeddingApiKey;
    return explicit.isNotEmpty ? explicit : Env.cloudAiApiKey;
  }

  String get _baseUrl {
    final raw = (baseUrl ?? Env.cloudEmbeddingBaseUrl).trim();
    return (raw.isEmpty ? Env.cloudAiBaseUrl : raw)
        .replaceAll(RegExp(r'/+$'), '');
  }

  String get _model => model ?? Env.cloudEmbeddingModel;

  @override
  Future<List<double>> embed(String text) async {
    final trimmed = text.trim();
    if (_key.isEmpty || trimmed.isEmpty) return const [];
    try {
      final payload = await transport.postJson(
        url: '$_baseUrl/embeddings',
        headers: {
          'Authorization': 'Bearer $_key',
          'Content-Type': 'application/json',
        },
        body: {
          'model': _model,
          'input': trimmed,
        },
      );
      return _parse(payload);
    } catch (_) {
      // Network error, auth failure or malformed response: degrade silently.
      return const [];
    }
  }

  List<double> _parse(String payload) {
    final decoded = jsonDecode(payload) as Map<String, dynamic>;
    final data = decoded['data'] as List<dynamic>?;
    if (data == null || data.isEmpty) return const [];
    final embedding =
        (data.first as Map<String, dynamic>)['embedding'] as List<dynamic>?;
    if (embedding == null) return const [];
    final vector = embedding.map((e) => (e as num).toDouble()).toList();
    return vector.isEmpty ? const [] : vector;
  }
}
