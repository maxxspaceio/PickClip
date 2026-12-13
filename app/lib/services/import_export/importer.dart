import 'dart:io';
import 'package:uuid/uuid.dart';
import '../../core/utils/url_normalizer.dart';
import '../../data/models/clip_item.dart';

/// Imports bookmarks and link lists into the local library.
class Importer {
  static const _uuid = Uuid();

  /// Parse a Netscape bookmark HTML file (`<a href="...">title</a>`).
  List<ClipItem> importBookmarkHtml(String html, {String userId = 'local-user'}) {
    final items = <ClipItem>[];
    final linkReg = RegExp(
      r'<a[^>]*href="([^"]+)"[^>]*>(.*?)</a>',
      caseSensitive: false,
      dotAll: true,
    );
    for (final match in linkReg.allMatches(html)) {
      final url = match.group(1)?.trim() ?? '';
      final title = match.group(2)?.trim() ?? '';
      if (url.isEmpty || !url.startsWith('http')) continue;
      items.add(_build(userId, url, title));
    }
    return items;
  }

  /// One URL per line; optional `title` after a tab or comma.
  List<ClipItem> importUrlList(String text, {String userId = 'local-user'}) {
    final items = <ClipItem>[];
    for (final line in text.split('\n')) {
      final trimmed = line.trim();
      if (trimmed.isEmpty) continue;
      final sep = trimmed.contains('\t') ? '\t' : ',';
      final parts = trimmed.split(sep);
      final url = parts.first.trim();
      final title = parts.length > 1 ? parts[1].trim() : url;
      if (!url.startsWith('http')) continue;
      items.add(_build(userId, url, title));
    }
    return items;
  }

  Future<List<ClipItem>> importFile(File file, {String userId = 'local-user'}) async {
    final text = await file.readAsString();
    if (file.path.toLowerCase().endsWith('.html') ||
        file.path.toLowerCase().endsWith('.htm')) {
      return importBookmarkHtml(text, userId: userId);
    }
    return importUrlList(text, userId: userId);
  }

  ClipItem _build(String userId, String url, String title) {
    final now = DateTime.now().toUtc();
    final canonical = UrlNormalizer.canonicalize(url);
    return ClipItem(
      id: _uuid.v4(),
      userId: userId,
      canonicalUrl: canonical,
      url: url,
      title: title.isEmpty ? canonical : title,
      clippedAt: now,
      createdAt: now,
      updatedAt: now,
    );
  }
}
