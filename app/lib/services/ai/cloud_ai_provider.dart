import 'dart:convert';

import '../../core/env.dart';
import 'ai_http_transport.dart';
import 'ai_provider.dart';
import 'ai_result.dart';

/// Cloud LLM backend. Calls an OpenAI-compatible `/chat/completions` endpoint
/// (DeepSeek, 豆包 Ark, OpenAI, etc.) and parses the structured JSON output.
///
/// When no API key is configured, or the request fails, it returns an empty
/// result so the app keeps working offline / without AI.
class CloudAiProvider implements AiProvider {
  const CloudAiProvider({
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

  String get _key => apiKey ?? Env.cloudAiApiKey;
  String get _baseUrl =>
      (baseUrl ?? Env.cloudAiBaseUrl).replaceAll(RegExp(r'/+$'), '');
  String get _model => model ?? Env.cloudAiModel;

  static const String _systemPrompt = '''
你是剪藏助手。用户会给你一篇网页正文，你需要输出严格的 JSON，不要输出任何额外文字或 markdown 代码块。
JSON 结构：
{
  "summary": "100-200 字中文摘要，概括核心内容",
  "category_path": "分类路径，用 / 分隔，例如 技术/AI/大模型；无法判断时为 null",
  "tags": ["3-6 个中文标签，简短名词"]
}
只输出 JSON。''';

  @override
  Future<AiOrganizeResult> organize({
    required String title,
    required String content,
    String? siteName,
  }) async {
    if (_key.isEmpty) return AiOrganizeResult.empty();
    try {
      final payload = await transport.postJson(
        url: '$_baseUrl/chat/completions',
        headers: {
          'Authorization': 'Bearer $_key',
          'Content-Type': 'application/json',
        },
        body: {
          'model': _model,
          'temperature': 0.2,
          'response_format': {'type': 'json_object'},
          'messages': [
            {'role': 'system', 'content': _systemPrompt},
            {
              'role': 'user',
              'content': _userPrompt(title, content, siteName),
            },
          ],
        },
      );
      return _parseResponse(payload);
    } catch (_) {
      // Network error, auth failure, or malformed response: degrade silently.
      return AiOrganizeResult.empty();
    }
  }

  String _userPrompt(String title, String content, String? siteName) {
    final buffer = StringBuffer()
      ..writeln('标题：$title');
    if (siteName != null && siteName.isNotEmpty) {
      buffer.writeln('来源：$siteName');
    }
    buffer.writeln('正文：');
    buffer.write(content);
    return buffer.toString();
  }

  AiOrganizeResult _parseResponse(String payload) {
    final decoded = jsonDecode(payload) as Map<String, dynamic>;
    final choices = decoded['choices'] as List<dynamic>?;
    if (choices == null || choices.isEmpty) return AiOrganizeResult.empty();
    final message = choices.first['message'] as Map<String, dynamic>?;
    final raw = message?['content'] as String?;
    if (raw == null || raw.trim().isEmpty) return AiOrganizeResult.empty();

    final data = jsonDecode(_extractJson(raw)) as Map<String, dynamic>;
    final summary = (data['summary'] ?? '').toString().trim();
    final categoryPath = _parseCategory(data['category_path']);
    final tags = _parseTags(data['tags']);

    if (summary.isEmpty && categoryPath == null && tags.isEmpty) {
      return AiOrganizeResult.empty();
    }
    return AiOrganizeResult(
      summary: summary,
      categoryPath: categoryPath,
      tags: tags,
    );
  }

  /// Strips ```json fences and surrounding prose, then extracts the first
  /// balanced JSON object.
  String _extractJson(String raw) {
    var text = raw.trim();
    final fence = RegExp(r'```(?:json)?\s*([\s\S]*?)```', caseSensitive: false);
    final match = fence.firstMatch(text);
    if (match != null) text = match.group(1)!.trim();
    final start = text.indexOf('{');
    final end = text.lastIndexOf('}');
    if (start >= 0 && end > start) return text.substring(start, end + 1);
    return text;
  }

  String? _parseCategory(dynamic value) {
    if (value == null) return null;
    if (value is List) {
      final parts = value
          .map((e) => e.toString().trim())
          .where((e) => e.isNotEmpty)
          .toList();
      return parts.isEmpty ? null : parts.join('/');
    }
    final text = value.toString().trim();
    return text.isEmpty ? null : text;
  }

  List<String> _parseTags(dynamic value) {
    final raw = <String>[];
    if (value is List) {
      raw.addAll(value.map((e) => e.toString()));
    } else if (value is String) {
      raw.addAll(value.split(RegExp(r'[,，、;；]')));
    }
    final seen = <String>{};
    final tags = <String>[];
    for (final t in raw) {
      final tag = t.trim();
      if (tag.isEmpty) continue;
      final key = tag.toLowerCase();
      if (seen.contains(key)) continue;
      seen.add(key);
      tags.add(tag);
      if (tags.length >= 10) break;
    }
    return tags;
  }
}
