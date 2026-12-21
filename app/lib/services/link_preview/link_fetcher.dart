import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import '../../core/utils/url_normalizer.dart';

/// Abstraction over the network fetch used by the capture screen.
///
/// A fake implementation can be injected in tests so preview parsing runs
/// offline; [HttpLinkFetcher] is the production implementation backed by
/// `dart:io`. Every failure (network error, non-200, non-HTML payload, empty
/// body) returns null instead of throwing: the caller still saves a URL-only
/// clip rather than blocking the capture flow.
abstract class LinkFetcher {
  Future<FetchedPage?> fetch(String url);
}

/// A successfully fetched page: final URL and raw HTML body.
class FetchedPage {
  const FetchedPage({required this.finalUrl, required this.html});

  final String finalUrl;
  final String html;
}

class HttpLinkFetcher implements LinkFetcher {
  HttpLinkFetcher({
    this.timeout = const Duration(seconds: 10),
    this.maxBytes = 512 * 1024,
    this.userAgent = 'PickClip/1.0',
  });

  final Duration timeout;
  final int maxBytes;
  final String userAgent;

  @override
  Future<FetchedPage?> fetch(String url) async {
    final uri = UrlNormalizer.parseHttpUri(url);
    if (uri == null) return null;

    final client = HttpClient();
    try {
      client.connectionTimeout = timeout;
      final request = await client.getUrl(uri);
      request.headers.set(HttpHeaders.userAgentHeader, userAgent);
      request.followRedirects = true;
      request.maxRedirects = 5;

      final response = await request.close().timeout(timeout);
      if (response.statusCode < 200 || response.statusCode >= 300) return null;

      final contentType = response.headers.contentType?.mimeType ?? '';
      if (contentType.isNotEmpty &&
          !contentType.contains('html') &&
          !contentType.contains('xhtml')) {
        return null;
      }

      final chunks = <int>[];
      await for (final chunk in response) {
        chunks.addAll(chunk);
        if (chunks.length > maxBytes) break;
      }
      final bytes = Uint8List.fromList(chunks);
      if (bytes.isEmpty) return null;

      final html = utf8.decode(bytes, allowMalformed: true);
      return FetchedPage(finalUrl: uri.toString(), html: html);
    } catch (_) {
      return null;
    } finally {
      client.close(force: true);
    }
  }
}
