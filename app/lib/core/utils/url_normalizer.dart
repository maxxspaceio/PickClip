import 'dart:convert';
import 'package:crypto/crypto.dart';

/// URL canonicalization and content hashing used for de-duplication.
class UrlNormalizer {
  UrlNormalizer._();

  static const _trackingParams = {
    'utm_source', 'utm_medium', 'utm_campaign', 'utm_term', 'utm_content',
    'spm', 'from', 'ref', 'ref_src', 'fbclid', 'gclid', 'mc_cid', 'mc_eid',
  };

  /// Adds an explicit `https://` scheme to user-typed links that omit one.
  ///
  /// `example.com/article` → `https://example.com/article`; protocol-relative
  /// `//example.com` keeps its `https:` scheme; links that already carry an
  /// `http://` / `https://` scheme are returned unchanged.
  static String ensureScheme(String rawUrl) {
    final raw = rawUrl.trim();
    if (raw.isEmpty) return raw;
    if (raw.startsWith('http://') || raw.startsWith('https://')) return raw;
    if (raw.startsWith('//')) return 'https:$raw';
    return 'https://$raw';
  }

  /// Parses [rawUrl] after scheme completion. Returns null when the value is
  /// empty, points at a non-http(s) scheme (`mailto:`, `javascript:` …) or has
  /// no usable host.
  static Uri? parseHttpUri(String rawUrl) {
    final trimmed = rawUrl.trim();
    if (trimmed.isEmpty) return null;
    final schemeMatch = RegExp(r'^([a-zA-Z][a-zA-Z0-9+.-]*):').firstMatch(trimmed);
    if (schemeMatch != null) {
      final scheme = schemeMatch.group(1)!.toLowerCase();
      if (scheme != 'http' && scheme != 'https') return null;
    }
    final ensured = ensureScheme(trimmed);
    final uri = Uri.tryParse(ensured);
    if (uri == null || uri.host.isEmpty) return null;
    final scheme = uri.scheme.toLowerCase();
    if (scheme != 'http' && scheme != 'https') return null;
    final host = uri.host.toLowerCase();
    if (host.isEmpty || host.contains('%')) return null;
    return uri;
  }

  /// Returns a trimmed, scheme-completed http(s) URL when [rawUrl] is a
  /// valid link; null otherwise. Used by the capture screen for validation.
  static String? validateUrl(String rawUrl) {
    final uri = parseHttpUri(rawUrl);
    return uri?.toString();
  }

  /// Lowercased host of [rawUrl] without a `www.` prefix, or an empty string
  /// when unparseable.
  static String hostOf(String rawUrl) {
    final host = parseHttpUri(rawUrl)?.host.toLowerCase() ?? '';
    return host.startsWith('www.') ? host.substring(4) : host;
  }

  /// Strip tracking parameters, lowercase host, drop fragment and trailing slash.
  static String canonicalize(String rawUrl) {
    final uri = parseHttpUri(rawUrl);
    if (uri == null) return rawUrl.trim();

    final query = Map<String, String>.from(uri.queryParameters)
      ..removeWhere((k, v) => _trackingParams.contains(k.toLowerCase()));
    // Sort remaining parameters by key so the same resource reached with a
    // different query order collapses to one canonical URL for de-duplication.
    final orderedQuery = <String, String>{
      for (final key in query.keys.toList()..sort()) key: query[key]!,
    };

    final host = uri.host.toLowerCase();
    var path = uri.path;
    if (path.length > 1 && path.endsWith('/')) path = path.substring(0, path.length - 1);

    return Uri(
      scheme: uri.scheme.isEmpty ? 'https' : uri.scheme,
      host: host,
      port: uri.hasPort ? uri.port : null,
      path: path,
      queryParameters: orderedQuery.isEmpty ? null : orderedQuery,
    ).toString();
  }

  /// Stable hash of extracted body text for duplicate detection.
  static String contentHash(String content) {
    final normalized = content.trim();
    return sha256.convert(utf8.encode(normalized)).toString();
  }
}
