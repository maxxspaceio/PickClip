import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:weaveclip/services/ai/ai_http_transport.dart';
import 'package:weaveclip/services/ai/cloud_ai_provider.dart';

class FakeTransport implements AiHttpTransport {
  FakeTransport(this.responder);

  final Future<String> Function(Map<String, dynamic> body) responder;
  int calls = 0;
  Map<String, dynamic>? lastBody;

  @override
  Future<String> postJson({
    required String url,
    required Map<String, String> headers,
    required Map<String, dynamic> body,
    Duration timeout = const Duration(seconds: 20),
  }) async {
    calls++;
    lastBody = body;
    return responder(body);
  }
}

/// Builds a realistic chat/completions envelope, escaping the assistant
/// content as a JSON string.
String _wrap(String content) => jsonEncode({
      'choices': [
        {
          'message': {'role': 'assistant', 'content': content},
        }
      ],
    });

void main() {
  test('parses valid structured JSON response', () async {
    final transport = FakeTransport(
      (_) async => _wrap(
        '{"summary":"这是一篇关于 Flutter 的文章。","category_path":"技术/移动端","tags":["Flutter","跨平台","Flutter"," 移动端 "]}',
      ),
    );
    final provider = CloudAiProvider(
      apiKey: 'test-key',
      baseUrl: 'https://example.com',
      model: 'test-model',
      transport: transport,
    );

    final result = await provider.organize(
      title: 'Flutter 入门',
      content: '正文内容',
      siteName: 'example.com',
    );

    expect(result.summary, '这是一篇关于 Flutter 的文章。');
    expect(result.categoryPath, '技术/移动端');
    expect(result.tags, ['Flutter', '跨平台', '移动端']);
    expect(transport.calls, 1);
    expect(transport.lastBody!['model'], 'test-model');
  });

  test('strips code fences and surrounding prose', () async {
    final transport = FakeTransport(
      (_) async => _wrap(
        '好的，结果如下：\n```json\n{"summary":"摘要","category_path":null,"tags":["标签"]}\n```',
      ),
    );
    final provider = CloudAiProvider(
      apiKey: 'test-key',
      baseUrl: 'https://example.com',
      transport: transport,
    );

    final result = await provider.organize(title: 't', content: 'c');
    expect(result.summary, '摘要');
    expect(result.tags, ['标签']);
    expect(result.categoryPath, isNull);
  });

  test('category as list is joined with slash', () async {
    final transport = FakeTransport(
      (_) async => _wrap(
        '{"summary":"s","category_path":["技术","AI","大模型"],"tags":[]}',
      ),
    );
    final provider = CloudAiProvider(
      apiKey: 'test-key',
      baseUrl: 'https://example.com',
      transport: transport,
    );

    final result = await provider.organize(title: 't', content: 'c');
    expect(result.categoryPath, '技术/AI/大模型');
  });

  test('comma-separated tags string is split and trimmed', () async {
    final transport = FakeTransport(
      (_) async => _wrap(
        '{"summary":"s","category_path":null,"tags":"AI, 大模型， 编程"}',
      ),
    );
    final provider = CloudAiProvider(
      apiKey: 'test-key',
      baseUrl: 'https://example.com',
      transport: transport,
    );

    final result = await provider.organize(title: 't', content: 'c');
    expect(result.tags, ['AI', '大模型', '编程']);
  });

  test('empty API key returns empty without calling transport', () async {
    final transport = FakeTransport((_) async => _wrap('{}'));
    final provider = CloudAiProvider(
      apiKey: '',
      baseUrl: 'https://example.com',
      transport: transport,
    );

    final result = await provider.organize(title: 't', content: 'c');
    expect(result.isEmpty, true);
    expect(transport.calls, 0);
  });

  test('malformed JSON degrades to empty without throwing', () async {
    final transport = FakeTransport(
      (_) async => '{"choices":[{"message":{"content":"不是 JSON"}}]}',
    );
    final provider = CloudAiProvider(
      apiKey: 'test-key',
      baseUrl: 'https://example.com',
      transport: transport,
    );

    final result = await provider.organize(title: 't', content: 'c');
    expect(result.isEmpty, true);
  });

  test('transport failure degrades to empty', () async {
    final transport = FakeTransport((_) async => throw Exception('network down'));
    final provider = CloudAiProvider(
      apiKey: 'test-key',
      baseUrl: 'https://example.com',
      transport: transport,
    );

    final result = await provider.organize(title: 't', content: 'c');
    expect(result.isEmpty, true);
  });
}
