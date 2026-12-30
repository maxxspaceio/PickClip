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
    this.acceptLanguage = 'zh-CN,zh;q=0.9,en;q=0.8',
  });

  final Duration timeout;
  final int maxBytes;
  final String userAgent;
  final String acceptLanguage;

  @override
  Future<FetchedPage?> fetch(String url) async {
    final uri = UrlNormalizer.parseHttpUri(url);
    if (uri == null) return null;

    final client = HttpClient();
    try {
      client.connectionTimeout = timeout;
      final request = await client.getUrl(uri);
      request.headers.set(HttpHeaders.userAgentHeader, userAgent);
      // Browser-like headers so ordinary blogs, news and doc sites serve the
      // full HTML article instead of a bot/consent shell.
      request.headers.set(HttpHeaders.acceptHeader,
          'text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8');
      request.headers.set(HttpHeaders.acceptLanguageHeader, acceptLanguage);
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

      final charset = _detectCharset(response, bytes);
      final html = _decodeBytes(bytes, charset);

      // Use the post-redirect URL so favicon and relative links resolve
      // against the page the browser actually landed on, not the first hop.
      final finalUrl = response.redirects.isNotEmpty
          ? response.redirects.last.location.toString()
          : uri.toString();
      // The redirect location may itself be relative to the previous hop;
      // resolve it against the current uri so relative assets on the final
      // page resolve correctly after a chain of redirects.
      final resolvedFinal = Uri.tryParse(finalUrl) == null
          ? finalUrl
          : uri.resolve(finalUrl).toString();
      return FetchedPage(finalUrl: resolvedFinal, html: html);
    } catch (_) {
      return null;
    } finally {
      client.close(force: true);
    }
  }

  /// Charset resolution order: Content-Type header parameter first, then a
  /// `<meta charset="…">` or `<meta http-equiv="Content-Type" …>` declared
  /// inside the first bytes of the body. The parser layer itself always works
  /// on a plain String; decoding lives here only.
  String? _detectCharset(HttpClientResponse response, Uint8List bytes) {
    final headerCharset = response.headers.contentType?.parameters['charset'];
    if (headerCharset != null && headerCharset.trim().isNotEmpty) {
      return headerCharset.trim();
    }

    // Peek the head with latin1 (byte-preserving) so the regex scan never
    // throws on non-UTF-8 legacy bytes.
    final preview = latin1.decode(
      bytes.length > 2048 ? bytes.sublist(0, 2048) : bytes,
    );
    final charsetMeta = RegExp(
      '<meta\\b[^>]*charset\\s*=\\s*["\']?([\\w-]+)',
      caseSensitive: false,
    ).firstMatch(preview);
    return charsetMeta?.group(1);
  }

  /// Decodes [bytes] according to [charset]. UTF-8 uses the tolerant
  /// `allowMalformed` decoder; single-byte legacy encodings fall back to
  /// [latin1] so unknown/invalid bytes never crash the fetch path.
  ///
  /// Limitation: Dart's built-in converters do not cover GBK / GB18030 /
  /// Big5 / Shift_JIS natively. Those pages decode as byte-preserving latin1
  /// (mojibake on non-ASCII text) rather than throwing; the offline parser
  /// still extracts ASCII-safe meta and title structure. A future iteration
  /// can plug in a dedicated CJK codec package without touching the parser.
  String _decodeBytes(Uint8List bytes, String? charset) {
    final name = charset?.toLowerCase().replaceAll('_', '-') ?? '';
    switch (name) {
      case '':
      case 'utf-8':
      case 'utf8':
      case 'utf8mb4':
        return utf8.decode(bytes, allowMalformed: true);
      case 'iso-8859-1':
      case 'latin1':
      case 'windows-1252':
      case 'cp1252':
        return latin1.decode(bytes);
      default:
        // gbk / gb18030 / gb2312 / big5 / euc-jp / shift_jis and friends:
        // keep byte-preserving latin1 fallback instead of risking a crash.
        return latin1.decode(bytes);
    }
  }
}
