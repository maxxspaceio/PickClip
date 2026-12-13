import 'dart:convert';
import 'dart:io';

/// Minimal JSON HTTP transport so [CloudAiProvider] can be tested without
/// network access. The default implementation uses dart:io, which works on
/// Windows / iOS / Android (the MVP targets).
abstract class AiHttpTransport {
  Future<String> postJson({
    required String url,
    required Map<String, String> headers,
    required Map<String, dynamic> body,
    Duration timeout,
  });
}

/// Default transport backed by [HttpClient].
class DartIoAiHttpTransport implements AiHttpTransport {
  const DartIoAiHttpTransport();

  @override
  Future<String> postJson({
    required String url,
    required Map<String, String> headers,
    required Map<String, dynamic> body,
    Duration timeout = const Duration(seconds: 20),
  }) async {
    final client = HttpClient()..connectionTimeout = timeout;
    try {
      final request = await client.postUrl(Uri.parse(url));
      headers.forEach(request.headers.set);
      request.headers.contentType = ContentType.json;
      request.write(jsonEncode(body));
      final response = await request.close().timeout(timeout);
      final payload = await response.transform(utf8.decoder).join();
      if (response.statusCode < 200 || response.statusCode >= 300) {
        throw HttpException('HTTP ${response.statusCode}: $payload');
      }
      return payload;
    } finally {
      client.close(force: true);
    }
  }
}
