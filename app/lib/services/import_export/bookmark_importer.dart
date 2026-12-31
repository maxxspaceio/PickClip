/// Bookmark / favorite-file parsers for third-party collections.
///
/// Supported open export formats (all parseable offline from a picked file,
/// no network call, OAuth or private API):
///
/// - Raindrop JSON export (`items[]` with link/title/excerpt/tags/created/collection)
/// - Instapaper CSV export (`Title,URL,Selection,Folder,Timestamp`)
/// - Pinboard JSON export (object keyed by URL) and Pinboard CSV export
/// - Netscape bookmark HTML (browser bookmarks, Pocket/OneNote exports,
///   folder `<H3>` → collection, `TAGS` attribute → tags, `NOTE` → excerpt)
/// - Generic CSV / URL list fallback for platforms without a public export
///   format (X, Bilibili, YouTube, Xiaohongshu, Weibo favorites).
///
/// Field mapping:
/// - folder / collection title → [ClipItem.collectionIds]
/// - tags → [ClipItem.tagIds]
/// - private note / selection / extended → [ClipItem.excerpt]
/// - saved timestamp → [ClipItem.clippedAt] / [ClipItem.createdAt]
/// - URL canonicalization and de-duplication reuse [UrlNormalizer].
///
/// Platforms that expose no public bulk export (private favorites behind an
/// OAuth API or login wall) are deliberately not wired here; this module never
/// performs authenticated fetching.
library;

import 'dart:convert';

import 'package:uuid/uuid.dart';

import '../../core/utils/url_normalizer.dart';
import '../../data/models/clip_item.dart';

/// Raw parsed record before it is turned into a [ClipItem]; keeps parser
/// concerns separate from row construction.
class BookmarkRecord {
  BookmarkRecord({
    required this.url,
    this.title,
    this.excerpt,
    this.author,
    this.siteName,
    this.tags = const [],
    this.collections = const [],
    this.savedAt,
    this.publishedAt,
    this.sourceFields = const {},
  });

  final String url;
  final String? title;
  final String? excerpt;
  final String? author;
  final String? siteName;
  final List<String> tags;
  final List<String> collections;

  /// Source column/element/attribute names → normalized semantic fields.
  /// The raw names are retained for import provenance and failure diagnostics.
  final Map<String, String> sourceFields;

  /// Time the bookmark was saved / clipped in the source service; maps to
  /// [ClipItem.clippedAt] / [ClipItem.createdAt].
  final DateTime? savedAt;

  /// Article publication date when the export exposes one separately from the
  /// save time; maps to [ClipItem.publishedAt]. Null when absent.
  final DateTime? publishedAt;
}

/// Pair returned by the JSON parser: parsed records and detected format.
class _JsonParse {
  const _JsonParse(this.records, this.format);
  final List<BookmarkRecord> records;
  final String format;
}

class BookmarkImporter {
  BookmarkImporter({Uuid? uuid}) : _uuid = uuid ?? const Uuid();
  final Uuid _uuid;

  /// Parses a picked file's [content] by [fileName] extension and format
  /// sniffing. Unknown text falls back to the generic URL list parser.
  List<ClipItem> parse(
    String content, {
    String? fileName,
    String userId = 'local-user',
  }) {
    final name = (fileName ?? '').toLowerCase();
    final trimmed = content.trim();
    if (trimmed.isEmpty) return const [];

    if (name.endsWith('.json') || _looksLikeJson(trimmed)) {
      final parsed = _parseJson(trimmed);
      return _toItems(parsed.records, userId, sourceFormat: parsed.format);
    }
    if (name.endsWith('.html') || name.endsWith('.htm')) {
      final records = parseBookmarkHtml(trimmed);
      return _toItems(records, userId, sourceFormat: 'netscape-html');
    }
    if (name.endsWith('.csv')) {
      final records = _parseCsvExport(trimmed);
      return _toItems(records, userId, sourceFormat: 'csv');
    }
    final records = _parseUrlList(trimmed);
    return _toItems(records, userId, sourceFormat: 'url-list');
  }

  /// Result of a JSON export parse: records plus the detected source format.
  _JsonParse _parseJson(String text) {
    final decoded = jsonDecode(text);
    if (decoded is List) {
      return _JsonParse(_parseRaindropArray(decoded), 'raindrop-json');
    }
    if (decoded is Map<String, dynamic>) {
      final items = decoded['items'];
      if (items is List) {
        return _JsonParse(_parseRaindropArray(items), 'raindrop-json');
      }
      return _JsonParse(_parsePinboardMap(decoded), 'pinboard-json');
    }
    return const _JsonParse([], 'json');
  }

  // ---------------------------------------------------------------------------
  // JSON: Raindrop array export and Pinboard object export
  // ---------------------------------------------------------------------------

  List<BookmarkRecord> _parseRaindropArray(List<dynamic> list) {
    final records = <BookmarkRecord>[];
    for (final raw in list) {
      if (raw is! Map<String, dynamic>) continue;
      final link = _string(raw['link']) ?? _string(raw['url']);
      if (link == null || !_isHttp(link)) continue;
      final tags = _stringList(raw['tags']);
      final collectionTitle = raw['collection'] is Map<String, dynamic>
          ? _string((raw['collection'] as Map<String, dynamic>)['title'])
          : null;
      final authorRaw = raw['author'] ?? raw['creator'];
      final author = authorRaw is Map<String, dynamic>
          ? _string(authorRaw['name'])
          : _string(authorRaw);
      final savedAt = _parseDate(raw['created'] ?? raw['createdAt'] ?? raw['added']);
      final publishedAt = _parseDate(
        raw['datePublished'] ?? raw['published'] ?? raw['publishedDate'] ?? raw['publicationDate'],
      );
      records.add(BookmarkRecord(
        url: link,
        title: _string(raw['title']),
        excerpt: _string(raw['excerpt']) ?? _string(raw['note']),
        author: author,
        tags: tags,
        collections: collectionTitle == null ? const [] : [collectionTitle],
        savedAt: savedAt,
        publishedAt: publishedAt,
        sourceFields: _raindropSourceFields(raw),
      ));
    }
    return records;
  }

  List<BookmarkRecord> _parsePinboardMap(Map<String, dynamic> map) {
    final records = <BookmarkRecord>[];
    map.forEach((url, raw) {
      if (raw is! Map<String, dynamic>) return;
      if (!_isHttp(url)) return;
      final tags = _splitTags(_string(raw['tags']));
      final savedAt = _parseDate(raw['time']);
      records.add(BookmarkRecord(
        url: url,
        title: _string(raw['description']),
        excerpt: _string(raw['extended']),
        tags: tags,
        savedAt: savedAt,
        sourceFields: _pinboardSourceFields(raw),
      ));
    });
    return records;
  }

  // ---------------------------------------------------------------------------
  // Netscape bookmark HTML: folder → collection, TAGS → tags, NOTE → excerpt
  // ---------------------------------------------------------------------------

  /// Exposed for unit tests; returns records with folder context attached.
  List<BookmarkRecord> parseBookmarkHtml(String html) {
    final records = <BookmarkRecord>[];
    final folderStack = <String>[];

    final folderReg = RegExp(
      r'<h3[^>]*>(.*?)</h3>',
      caseSensitive: false,
      dotAll: true,
    );
    final linkReg = RegExp(
      r'<a\b[^>]*href="([^"]*)"[^>]*>(.*?)</a>',
      caseSensitive: false,
      dotAll: true,
    );
    final tagsReg = RegExp(r'tags\s*=\s*"([^"]*)"', caseSensitive: false);
    final addDateReg = RegExp(r'add_date\s*=\s*"([^"]*)"', caseSensitive: false);
    // Netscape notes live in the `<DD>` element following their anchor; the
    // note runs until the next `<DT>`, `<DL>`, `</DL>` or end of markup.
    final noteReg = RegExp(
      r'<dd[^>]*>(.*?)(?=<dt|<dl|</dl|<a\b|$)',
      caseSensitive: false,
      dotAll: true,
    );

    final tokens = RegExp(
      r'<h3[^>]*>.*?</h3>|<a\b[^>]*>.*?</a>|<dd[^>]*>.*?(?=<dt|<dl|</dl|<a\b|$)',
      caseSensitive: false,
      dotAll: true,
    ).allMatches(html);

    for (final token in tokens) {
      final text = token.group(0)!;
      if (folderReg.hasMatch(text)) {
        final match = folderReg.firstMatch(text)!;
        final name = _decode(match.group(1)?.trim() ?? '');
        folderStack
          ..clear()
          ..add(name);
        continue;
      }
      if (noteReg.hasMatch(text)) {
        final note = _decode(_stripTags(noteReg.firstMatch(text)?.group(1) ?? ''));
        if (note.isNotEmpty && records.isNotEmpty) {
          final last = records.last;
          records[records.length - 1] = BookmarkRecord(
            url: last.url,
            title: last.title,
            excerpt: note,
            author: last.author,
            siteName: last.siteName,
            tags: last.tags,
            collections: last.collections,
            savedAt: last.savedAt,
            sourceFields: {
              ...last.sourceFields,
              'DD': 'excerpt',
            },
          );
        }
        continue;
      }
      final linkMatch = linkReg.firstMatch(text);
      if (linkMatch == null) continue;
      final url = linkMatch.group(1)?.trim() ?? '';
      if (!_isHttp(url)) continue;
      final anchor = linkMatch.group(0)!;
      final tags = _splitTags(tagsReg.firstMatch(anchor)?.group(1) ?? '');
      final dateRaw = addDateReg.firstMatch(anchor)?.group(1);
      final savedAt = _parseUnixSeconds(dateRaw);
      final title = _decode(linkMatch.group(2)?.trim() ?? '');
      records.add(BookmarkRecord(
        url: url,
        title: title.isEmpty ? null : title,
        tags: tags,
        collections: List.unmodifiable(folderStack),
        savedAt: savedAt,
        sourceFields: {
          'href': 'url',
          'A:text': 'title',
          if (tagsReg.hasMatch(anchor)) 'TAGS': 'tag',
          if (addDateReg.hasMatch(anchor)) 'ADD_DATE': 'savedAt',
          if (folderStack.isNotEmpty) 'H3': 'collection',
        },
      ));
    }
    return records;
  }

  // ---------------------------------------------------------------------------
  // CSV exports: Instapaper `Title,URL,Selection,Folder,Timestamp`,
  // Pinboard `url,description,extended,time,tags,...`, generic URL/title CSV.
  // ---------------------------------------------------------------------------

  List<BookmarkRecord> _parseCsvExport(String text) {
    final rows = _parseCsvRows(text);
    if (rows.isEmpty) return const [];

    var urlCol = 0;
    var titleCol = 1;
    var excerptCol = -1;
    var folderCol = -1;
    var tagsCol = -1;
    var siteCol = -1;
    var authorCol = -1;
    var dateCol = -1;
    var publishedCol = -1;
    var hasHeader = false;

    final firstRow = rows.first;
    final sourceFields = <String, String>{};
    void mapColumn(int col, String semantic) {
      if (col < 0 || col >= firstRow.length) return;
      final rawName = firstRow[col].trim();
      if (rawName.isNotEmpty) sourceFields[rawName] = semantic;
    }

    final looksLikeHeader =
        firstRow.every((c) => !c.trim().startsWith('http'));
    if (looksLikeHeader) {
      final header = firstRow.map((c) => c.trim().toLowerCase()).toList();
      for (var i = 0; i < header.length; i++) {
        final h = header[i];
        if (h.contains('url') || h.contains('网址') || h.contains('link')) {
          urlCol = i;
          hasHeader = true;
        } else if (h.contains('title') || h.contains('标题') || h.contains('name')) {
          titleCol = i;
          hasHeader = true;
        } else if (h.contains('selection') || h.contains('note') ||
            h.contains('extended') || h.contains('excerpt') || h.contains('备注')) {
          excerptCol = i;
        } else if (h.contains('folder') || h.contains('collection') ||
            h.contains('集合') || h.contains('目录')) {
          folderCol = i;
        } else if (h.contains('tag') || h.contains('标签')) {
          tagsCol = i;
        } else if (h.contains('site') || h.contains('站点') ||
            h.contains('来源') || h.contains('domain')) {
          siteCol = i;
        } else if (h.contains('author') || h.contains('作者')) {
          authorCol = i;
        } else if (h.contains('published') || h.contains('publish') ||
            h.contains('发布') || h.contains('发表')) {
          publishedCol = i;
        } else if (h.contains('time') || h.contains('date') || h.contains('saved')) {
          dateCol = i;
        }
      }
    }

    if (hasHeader) {
      mapColumn(urlCol, 'url');
      mapColumn(titleCol, 'title');
      mapColumn(excerptCol, 'excerpt');
      mapColumn(folderCol, 'collection');
      mapColumn(tagsCol, 'tag');
      mapColumn(siteCol, 'siteName');
      mapColumn(authorCol, 'author');
      mapColumn(dateCol, 'savedAt');
      mapColumn(publishedCol, 'publishedAt');
    } else {
      // Position-based fallback for headerless CSV/TSV exports.
      sourceFields['column_0'] = 'url';
      if (titleCol == 1) sourceFields['column_1'] = 'title';
      if (excerptCol >= 0) {
        sourceFields['column_$excerptCol'] = 'excerpt';
      }
    }

    final records = <BookmarkRecord>[];
    final start = hasHeader ? 1 : 0;
    for (var r = start; r < rows.length; r++) {
      final row = rows[r];
      if (row.isEmpty) continue;
      String cell(int col) => col >= 0 && col < row.length ? row[col].trim() : '';
      final url = cell(urlCol);
      if (!_isHttp(url)) continue;
      final folder = cell(folderCol);
      records.add(BookmarkRecord(
        url: url,
        title: cell(titleCol).isEmpty ? null : cell(titleCol),
        excerpt: excerptCol >= 0 && cell(excerptCol).isEmpty
            ? null
            : cell(excerptCol),
        siteName: siteCol >= 0 && cell(siteCol).isEmpty ? null : cell(siteCol),
        author: authorCol >= 0 && cell(authorCol).isEmpty ? null : cell(authorCol),
        tags: _splitTags(cell(tagsCol)),
        collections: folder.isEmpty ? const [] : [folder],
        savedAt: _parseDate(cell(dateCol)),
        publishedAt: publishedCol >= 0 ? _parseDate(cell(publishedCol)) : null,
        sourceFields: Map<String, String>.from(sourceFields),
      ));
    }
    return records;
  }

  static final RegExp _markdownLink =
      RegExp(r'\[([^\]]*)\]\((https?://[^)\s]+)\)');

  List<BookmarkRecord> _parseUrlList(String text) {
    final records = <BookmarkRecord>[];
    for (final line in text.split('\n')) {
      final trimmed = line.trim();
      if (trimmed.isEmpty) continue;
      final markdown = _markdownLink.firstMatch(trimmed);
      if (markdown != null) {
        final title = markdown.group(1)?.trim();
        records.add(BookmarkRecord(
          url: markdown.group(2)!,
          title: title == null || title.isEmpty ? null : title,
        ));
        continue;
      }
      final sep = trimmed.contains('\t') ? '\t' : ',';
      final parts = trimmed.split(sep);
      final url = parts.first.trim();
      if (!_isHttp(url)) continue;
      final title = parts.length > 1 && parts[1].trim().isNotEmpty
          ? parts[1].trim()
          : null;
      records.add(BookmarkRecord(url: url, title: title));
    }
    return records;
  }

  // ---------------------------------------------------------------------------
  // Record → ClipItem
  // ---------------------------------------------------------------------------

  List<ClipItem> _toItems(
    List<BookmarkRecord> records,
    String userId, {
    required String sourceFormat,
  }) {
    final now = DateTime.now().toUtc();
    return records.map((record) {
      final canonical = UrlNormalizer.canonicalize(record.url);
      final savedAt = record.savedAt?.toUtc() ?? now;
      final publishedAt = record.publishedAt?.toUtc();
      final tags = _normalize(record.tags);
      final collections = _normalize(record.collections);
      return ClipItem(
        id: _uuid.v4(),
        userId: userId,
        canonicalUrl: canonical,
        url: record.url,
        title: (record.title == null || record.title!.isEmpty)
            ? canonical
            : record.title!,
        siteName: _siteName(record.siteName, record.url),
        author: record.author,
        excerpt: record.excerpt?.trim().isEmpty == true ? null : record.excerpt?.trim(),
        publishedAt: publishedAt,
        tagIds: tags,
        collectionIds: collections,
        clippedAt: savedAt,
        createdAt: savedAt,
        updatedAt: now,
        metadata: {
          'imported': true,
          'sourceFormat': sourceFormat,
          if (record.sourceFields.isNotEmpty)
            'sourceFields': Map<String, String>.from(record.sourceFields),
        },
      );
    }).toList();
  }

  // ---------------------------------------------------------------------------
  // Shared parsing helpers
  // ---------------------------------------------------------------------------

  static bool _isHttp(String url) =>
      url.startsWith('http://') || url.startsWith('https://');

  /// Actual Raindrop JSON keys present on one record and their normalized
  /// semantic fields. Nested object paths use dotted notation.
  static Map<String, String> _raindropSourceFields(Map<String, dynamic> raw) {
    final fields = <String, String>{};
    void putIfPresent(String key, String semantic) {
      if (raw[key] != null) fields[key] = semantic;
    }

    putIfPresent('link', 'url');
    putIfPresent('url', 'url');
    putIfPresent('title', 'title');
    putIfPresent('excerpt', 'excerpt');
    putIfPresent('note', 'excerpt');
    putIfPresent('tags', 'tag');
    putIfPresent('author', 'author');
    putIfPresent('creator', 'author');
    putIfPresent('created', 'savedAt');
    putIfPresent('createdAt', 'savedAt');
    putIfPresent('added', 'savedAt');
    putIfPresent('datePublished', 'publishedAt');
    putIfPresent('published', 'publishedAt');
    putIfPresent('publishedDate', 'publishedAt');
    putIfPresent('publicationDate', 'publishedAt');

    final collection = raw['collection'];
    if (collection is Map<String, dynamic>) {
      if (collection['title'] != null) {
        fields['collection.title'] = 'collection';
      }
    } else if (collection != null) {
      fields['collection'] = 'collection';
    }

    final author = raw['author'] ?? raw['creator'];
    if (author is Map<String, dynamic> && author['name'] != null) {
      fields['author.name'] = 'author';
    }
    return fields;
  }

  /// Actual Pinboard JSON fields present on one record. The URL is the map's
  /// object key and remains the record's canonical URL rather than a column.
  static Map<String, String> _pinboardSourceFields(Map<String, dynamic> raw) {
    final fields = <String, String>{};
    if (raw['description'] != null) fields['description'] = 'title';
    if (raw['extended'] != null) fields['extended'] = 'excerpt';
    if (raw['tags'] != null) fields['tags'] = 'tag';
    if (raw['time'] != null) fields['time'] = 'savedAt';
    return fields;
  }

  static String? _string(Object? value) {
    if (value == null) return null;
    final text = value.toString().trim();
    return text.isEmpty ? null : text;
  }

  static List<String> _stringList(Object? value) {
    if (value is List) return value.map((e) => e.toString()).toList();
    return _splitTags(value?.toString());
  }

  static List<String> _splitTags(String? raw) {
    if (raw == null || raw.trim().isEmpty) return const [];
    final parts = raw
        .split(RegExp(r'[,\s;，、]+'))
        .map((e) => e.trim())
        .where((e) => e.isNotEmpty)
        .toList();
    return _dedupe(parts);
  }

  static List<String> _normalize(List<String> input) =>
      _dedupe(input.map((e) => e.trim()).where((e) => e.isNotEmpty).toList());

  /// Keeps an explicit source name when present; otherwise falls back to the
  /// URL host so imported bookmarks still group under a source in filters.
  static String? _siteName(String? explicit, String url) {
    final value = explicit?.trim();
    if (value != null && value.isNotEmpty) return value;
    final host = UrlNormalizer.hostOf(url);
    return host.isEmpty ? null : host;
  }

  static List<String> _dedupe(List<String> input) {
    final seen = <String>{};
    final out = <String>[];
    for (final e in input) {
      if (seen.add(e)) out.add(e);
    }
    return out;
  }

  static DateTime? _parseDate(Object? value) {
    if (value == null) return null;
    final text = value.toString().trim();
    if (text.isEmpty) return null;
    final numeric = int.tryParse(text);
    if (numeric != null) return _parseEpoch(text);
    return DateTime.tryParse(text);
  }

  /// Netscape `ADD_DATE` and most CSV exports store Unix seconds; some newer
  /// exports carry 13-digit epoch milliseconds. A 13-or-more-digit number is
  /// treated as milliseconds, everything else as seconds.
  static DateTime? _parseUnixSeconds(String? raw) => _parseEpoch(raw);

  static DateTime? _parseEpoch(String? raw) {
    if (raw == null || raw.trim().isEmpty) return null;
    final digits = raw.trim();
    final number = int.tryParse(digits);
    if (number == null) return null;
    final isMillis = digits.length >= 13;
    final epoch = DateTime.utc(1970, 1, 1);
    return epoch
        .add(isMillis ? Duration(milliseconds: number) : Duration(seconds: number))
        .toUtc();
  }

  static String _decode(String input) {
    var text = _stripTags(input)
        .replaceAll('&amp;', '&')
        .replaceAll('&lt;', '<')
        .replaceAll('&gt;', '>')
        .replaceAll('&quot;', '"')
        .replaceAll('&#39;', "'")
        .replaceAll('&nbsp;', ' ');
    final numeric = RegExp(r'&#x([0-9a-fA-F]+);|&#(\d+);');
    text = text.replaceAllMapped(numeric, (m) {
      final hex = m.group(1);
      final dec = m.group(2);
      final code =
          hex != null ? int.tryParse(hex, radix: 16) : int.tryParse(dec ?? '');
      return code == null ? m.group(0)! : String.fromCharCode(code);
    });
    return text.trim();
  }

  static String _stripTags(String input) =>
      input.replaceAll(RegExp(r'<[^>]+>'), ' ').replaceAll(RegExp(r'\s+'), ' ');

  static bool _looksLikeJson(String text) =>
      text.startsWith('{') || text.startsWith('[');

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
}
