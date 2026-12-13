import 'dart:convert';
import 'package:crypto/crypto.dart';

/// URL canonicalization and content hashing used for de-duplication.
class UrlNormalizer {
  UrlNormalizer._();

  static const _trackingParams = {
    'utm_source', 'utm_medium', 'utm_campaign', 'utm_term', 'utm_content',
    'spm', 'from', 'ref', 'ref_src', 'fbclid', 'gclid', 'mc_cid', 'mc_eid',
  };

  /// Strip tracking parameters, lowercase host, drop fragment and trailing slash.
  static String canonicalize(String rawUrl) {
    final uri = Uri.tryParse(rawUrl.trim());
    if (uri == null) return rawUrl.trim();

    final query = Map<String, String>.from(uri.queryParameters)
      ..removeWhere((k, v) => _trackingParams.contains(k.toLowerCase()));

    final host = uri.host.toLowerCase();
    var path = uri.path;
    if (path.length > 1 && path.endsWith('/')) path = path.substring(0, path.length - 1);

    return Uri(
      scheme: uri.scheme.isEmpty ? 'https' : uri.scheme,
      host: host,
      port: uri.hasPort ? uri.port : null,
      path: path,
      queryParameters: query.isEmpty ? null : query,
    ).toString();
  }

  /// Stable hash of extracted body text for duplicate detection.
  static String contentHash(String content) {
    final normalized = content.trim();
    return sha256.convert(utf8.encode(normalized)).toString();
  }
}
