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

  /// Parse a CSV export. Recognizes a header row with url/title/site columns
  /// (English or Chinese); falls back to first column = url, second = title.
  /// Quoted fields, commas inside quotes and doubled quotes are handled.
  List<ClipItem> importCsv(String text, {String userId = 'local-user'}) {
    final rows = _parseCsvRows(text);
    if (rows.isEmpty) return const [];

    var urlCol = 0;
    var titleCol = 1;
    var siteCol = -1;
    var hasHeader = false;

    // A header row is label-only: no cell starts with http. A data row whose
    // first cell is a URL must never be treated as a header, even if a cell
    // happens to contain a keyword like "链接".
    final firstRow = rows.first;
    final looksLikeHeader =
        firstRow.every((c) => !c.trim().startsWith('http'));
    if (looksLikeHeader) {
      final header = firstRow.map((c) => c.trim().toLowerCase()).toList();
      for (var i = 0; i < header.length; i++) {
        final h = header[i];
        if (h.contains('url') || h.contains('网址') || h.contains('link')) {
          urlCol = i;
          hasHeader = true;
        } else if (h.contains('title') || h.contains('标题') || h.contains('名称') || h == 'name') {
          titleCol = i;
          hasHeader = true;
        } else if (h.contains('site') || h.contains('站点') || h.contains('来源') || h.contains('domain')) {
          siteCol = i;
        }
      }
    }

    final items = <ClipItem>[];
    final start = hasHeader ? 1 : 0;
    for (var r = start; r < rows.length; r++) {
      final row = rows[r];
      if (row.isEmpty) continue;
      final url = urlCol < row.length ? row[urlCol].trim() : '';
      if (!url.startsWith('http')) continue;
      final title = titleCol < row.length ? row[titleCol].trim() : '';
      final siteRaw = siteCol >= 0 && siteCol < row.length ? row[siteCol].trim() : '';
      final site = siteRaw.isEmpty ? null : siteRaw;
      items.add(_build(userId, url, title, siteName: site));
    }
    return items;
  }

  /// Dispatch by file extension: `.html/.htm` → bookmarks, `.csv` → CSV,
  /// everything else → one URL per line.
  List<ClipItem> importText(
    String text, {
    String? fileName,
    String userId = 'local-user',
  }) {
    final name = (fileName ?? '').toLowerCase();
    if (name.endsWith('.html') || name.endsWith('.htm')) {
      return importBookmarkHtml(text, userId: userId);
    }
    if (name.endsWith('.csv')) {
      return importCsv(text, userId: userId);
    }
    return importUrlList(text, userId: userId);
  }

  Future<List<ClipItem>> importFile(File file, {String userId = 'local-user'}) async {
    final text = await file.readAsString();
    return importText(text, fileName: file.path, userId: userId);
  }

  /// Quote-aware CSV row splitter.
  static List<List<String>> _parseCsvRows(String text) {
    final rows = <List<String>>[];
    var row = <String>[];
    var field = StringBuffer();
    var inQuotes = false;

    void pushField() {
      row.add(field.toString());
      field.clear();
    }

    for (var i = 0; i < text.length; i++) {
      final ch = text[i];
      if (inQuotes) {
        if (ch == '"') {
          if (i + 1 < text.length && text[i + 1] == '"') {
            field.write('"');
            i++;
          } else {
            inQuotes = false;
          }
        } else {
          field.write(ch);
        }
      } else if (ch == '"') {
        inQuotes = true;
      } else if (ch == ',') {
        pushField();
      } else if (ch == '\n') {
        pushField();
        rows.add(row);
        row = [];
      } else if (ch == '\r') {
        // skip carriage return
      } else {
        field.write(ch);
      }
    }
    if (field.isNotEmpty || row.isNotEmpty) {
      pushField();
      rows.add(row);
    }
    return rows.where((r) => r.any((c) => c.trim().isNotEmpty)).toList();
  }

  ClipItem _build(String userId, String url, String title, {String? siteName}) {
    final now = DateTime.now().toUtc();
    final canonical = UrlNormalizer.canonicalize(url);
    return ClipItem(
      id: _uuid.v4(),
      userId: userId,
      canonicalUrl: canonical,
      url: url,
      title: title.isEmpty ? canonical : title,
      siteName: siteName,
      clippedAt: now,
      createdAt: now,
      updatedAt: now,
    );
  }
}
