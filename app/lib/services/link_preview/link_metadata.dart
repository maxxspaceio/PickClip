/// Pure HTML metadata and body-text extraction for a pasted link.
///
/// The parser works on a raw HTML string with no DOM dependency, so it can be
/// unit-tested offline and reused on desktop and mobile. Network fetching
/// lives in [LinkFetcher]; this module only interprets the returned markup.
library;

import '../../core/utils/url_normalizer.dart';
import 'site_adapters.dart';

/// Metadata extracted from a fetched web page.
class LinkMetadata {
  const LinkMetadata({
    required this.title,
    this.siteName,
    this.author,
    this.description,
    this.publishedAt,
    this.favicon,
    this.platform,
    this.content,
    this.wordCount = 0,
    this.readingMinutes = 0,
  });

  /// Page title (og:title / twitter:title / `<title>`), may be empty.
  final String title;
  /// Site / publisher name (og:site_name), falls back to the host.
  final String? siteName;
  /// Article author when exposed by Open Graph or a `meta[name=author]`.
  final String? author;
  /// Page description (og:description / meta description).
  final String? description;
  /// Raw publication timestamp string; caller parses it with `DateTime.tryParse`.
  final String? publishedAt;
  /// Absolute favicon URL when a `<link rel=icon>` was found.
  final String? favicon;
  /// Stable adapter id matched from the URL host; null when generic fallback.
  final String? platform;
  /// Extracted main body text, trimmed and whitespace-collapsed.
  final String? content;
  final int wordCount;
  final int readingMinutes;

  bool get hasContent => (content ?? '').trim().isNotEmpty;

  /// Parses [html] markup into metadata. [baseUrl] is the final fetched URL,
  /// used to resolve relative favicon / link targets.
  factory LinkMetadata.parseHtml(String html, {required String baseUrl}) {
    final parser = _HtmlParser(html, baseUrl);
    final adapter = matchSiteAdapter(baseUrl);
    return parser.parse(adapter: adapter);
  }
}

class _HtmlParser {
  _HtmlParser(this.html, this.baseUrl);

  final String html;
  final String baseUrl;

  static final _metaTag = RegExp(r'<meta\b[^>]*>', caseSensitive: false);
  static final _titleTag = RegExp(r'<title\b[^>]*>(.*?)</title>', dotAll: true, caseSensitive: false);
  static final _comment = RegExp(r'<!--.*?-->', dotAll: true);
  static final _droppedBlock = RegExp(
    r'<(script|style|noscript|svg|template)\b[^>]*>.*?</\1>',
    dotAll: true,
    caseSensitive: false,
  );
  static final _articleTag = RegExp(r'<article\b[^>]*>(.*?)</article>', dotAll: true, caseSensitive: false);
  static final _mainTag = RegExp(r'<main\b[^>]*>(.*?)</main>', dotAll: true, caseSensitive: false);
  static final _bodyTag = RegExp(r'<body\b[^>]*>(.*?)</body>', dotAll: true, caseSensitive: false);
  static final _tag = RegExp(r'<[^>]+>');
  static final _faviconLink = RegExp(
    r'<link\b[^>]*rel\s*=\s*"[^"]*(?:icon|shortcut icon)[^"]*"[^>]*>',
    caseSensitive: false,
  );

  LinkMetadata parse({SiteAdapter? adapter}) {
    final title = _firstMeta(['og:title', 'twitter:title']).ifEmpty(_titleFromTag());
    final siteName = _firstMeta(['og:site_name']).ifEmpty(adapter?.label ?? _hostSiteName());
    final author = _firstMeta(['article:author', 'og:author', 'author', 'twitter:creator']);
    final description = _firstMeta(['og:description', 'description']);
    final publishedAt = _firstMeta(['article:published_time', 'og:article:published_time', 'date', 'publishdate']);
    final favicon = _faviconUrl();
    final content = _mainText();
    final wordCount = _countWords(content);
    final readingMinutes = wordCount == 0 ? 0 : (wordCount / 400).round().clamp(1, 60 * 24);

    return LinkMetadata(
      title: title.trim(),
      siteName: siteName.trim().isEmpty ? null : siteName.trim(),
      author: author.trim().isEmpty ? null : author.trim(),
      description: description.trim().isEmpty ? null : description.trim(),
      publishedAt: publishedAt.trim().isEmpty ? null : publishedAt.trim(),
      favicon: favicon,
      platform: adapter?.id,
      content: content,
      wordCount: wordCount,
      readingMinutes: readingMinutes,
    );
  }

  String _titleFromTag() {
    final match = _titleTag.firstMatch(html);
    return match == null ? '' : _decode(match.group(1) ?? '');
  }

  String _hostSiteName() {
    final host = UrlNormalizer.hostOf(baseUrl);
    return host.startsWith('www.') ? host.substring(4) : host;
  }

  /// Reads the `content` attribute of the first `<meta>` whose `name` or
  /// `property` matches one of [names] (case-insensitive).
  String _firstMeta(List<String> names) {
    final wanted = names.map((n) => n.toLowerCase()).toSet();
    for (final match in _metaTag.allMatches(html)) {
      final tag = match.group(0) ?? '';
      final key = (_attr(tag, 'property').ifEmpty(_attr(tag, 'name'))).toLowerCase();
      if (wanted.contains(key)) {
        final content = _attr(tag, 'content');
        if (content.trim().isNotEmpty) return content;
      }
    }
    return '';
  }

  String _attr(String tag, String key) {
    final pattern = RegExp('$key\\s*=\\s*"([^"]*)"', caseSensitive: false);
    final match = pattern.firstMatch(tag);
    if (match != null) return match.group(1) ?? '';
    final single = RegExp("$key\\s*=\\s*'([^']*)'", caseSensitive: false);
    return single.firstMatch(tag)?.group(1) ?? '';
  }

  String? _faviconUrl() {
    final match = _faviconLink.firstMatch(html);
    if (match == null) return null;
    final href = _attr(match.group(0) ?? '', 'href').trim();
    if (href.isEmpty) return null;
    return _resolve(href);
  }

  String _resolve(String href) {
    if (href.startsWith('http://') || href.startsWith('https://')) return href;
    final base = Uri.tryParse(baseUrl);
    if (base == null) return href;
    return base.resolve(href).toString();
  }

  String _mainText() {
    var region = html;
    final article = _articleTag.firstMatch(html);
    final main = _mainTag.firstMatch(html);
    final body = _bodyTag.firstMatch(html);
    if (article != null) {
      region = article.group(1) ?? region;
    } else if (main != null) {
      region = main.group(1) ?? region;
    } else if (body != null) {
      region = body.group(1) ?? region;
    }

    region = region.replaceAll(_comment, ' ');
    region = region.replaceAll(_droppedBlock, ' ');
    region = region.replaceAll(_tag, ' ');
    final text = _decode(region);
    final collapsed = text.replaceAll(RegExp(r'\s+'), ' ').trim();
    if (collapsed.length <= 20000) return collapsed;
    return collapsed.substring(0, 20000);
  }

  String _decode(String input) {
    var text = input
        .replaceAll('&amp;', '&')
        .replaceAll('&lt;', '<')
        .replaceAll('&gt;', '>')
        .replaceAll('&quot;', '"')
        .replaceAll('&#39;', "'")
        .replaceAll('&apos;', "'")
        .replaceAll('&nbsp;', ' ');
    final numeric = RegExp(r'&#x([0-9a-fA-F]+);|&#(\d+);');
    text = text.replaceAllMapped(numeric, (m) {
      final hex = m.group(1);
      final dec = m.group(2);
      final code = hex != null ? int.tryParse(hex, radix: 16) : int.tryParse(dec ?? '');
      return code == null ? m.group(0)! : String.fromCharCode(code);
    });
    return text;
  }

  int _countWords(String? text) {
    if (text == null || text.isEmpty) return 0;
    final cjk = RegExp(r'[\u4e00-\u9fff]').allMatches(text).length;
    final words = RegExp(r'[A-Za-z0-9]+').allMatches(text).length;
    return cjk + words;
  }
}

extension on String {
  String ifEmpty(String fallback) => trim().isEmpty ? fallback : this;
}
