import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:weaveclip/services/ai/ai_http_transport.dart';
import 'package:weaveclip/services/ai/embedding_provider.dart';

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

String _wrap(List<double> vector) => jsonEncode({
      'data': [
        {'embedding': vector},
      ],
    });

void main() {
  test('parses data[0].embedding and sends model + input', () async {
    final transport = FakeTransport(
      (_) async => _wrap([0.1, 0.2, 0.3]),
    );
    final provider = CloudEmbeddingProvider(
      apiKey: 'test-key',
      baseUrl: 'https://example.com',
      model: 'bge-m3',
      transport: transport,
    );

    final vector = await provider.embed('一篇关于 Flutter 的文章');

    expect(vector, [0.1, 0.2, 0.3]);
    expect(transport.calls, 1);
    expect(transport.lastBody!['model'], 'bge-m3');
    expect(transport.lastBody!['input'], '一篇关于 Flutter 的文章');
  });

  test('empty API key returns empty without calling transport', () async {
    final transport = FakeTransport((_) async => _wrap([0.1]));
    final provider = CloudEmbeddingProvider(
      apiKey: '',
      baseUrl: 'https://example.com',
      model: 'bge-m3',
      transport: transport,
    );

    final vector = await provider.embed('text');

    expect(vector, isEmpty);
    expect(transport.calls, 0);
  });

  test('empty text returns empty without calling transport', () async {
    final transport = FakeTransport((_) async => _wrap([0.1]));
    final provider = CloudEmbeddingProvider(
      apiKey: 'test-key',
      baseUrl: 'https://example.com',
      model: 'bge-m3',
      transport: transport,
    );

    final vector = await provider.embed('   ');

    expect(vector, isEmpty);
    expect(transport.calls, 0);
  });

  test('malformed envelope degrades to empty without throwing', () async {
    final transport = FakeTransport((_) async => jsonEncode({'error': 'bad'}));
    final provider = CloudEmbeddingProvider(
      apiKey: 'test-key',
      baseUrl: 'https://example.com',
      model: 'bge-m3',
      transport: transport,
    );

    final vector = await provider.embed('text');

    expect(vector, isEmpty);
  });

  test('transport failure degrades to empty', () async {
    final transport = FakeTransport((_) async => throw Exception('network'));
    final provider = CloudEmbeddingProvider(
      apiKey: 'test-key',
      baseUrl: 'https://example.com',
      model: 'bge-m3',
      transport: transport,
    );

    final vector = await provider.embed('text');

    expect(vector, isEmpty);
  });
}
