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

import 'package:path/path.dart' as p;
import 'package:uuid/uuid.dart';

import '../../core/utils/url_normalizer.dart';
import '../../data/models/clip_item.dart';
import '../../data/sync/attachment_paths.dart';

/// Raw parsed record before it is turned into a [ClipItem]; keeps parser
/// concerns separate from row construction.
class BookmarkRecord {
  BookmarkRecord({
    required this.url,
    this.canonicalUrl,
    this.title,
    this.excerpt,
    this.content,
    this.author,
    this.siteName,
    this.sourcePath,
    this.tags = const [],
    this.collections = const [],
    this.savedAt,
    this.publishedAt,
    this.sourceFields = const {},
    this.wikilinks = const [],
    this.attachmentReferences = const [],
  });

  final String url;

  /// Optional stable dedup key when [url] is a device-local file locator
  /// that can change after a vault move or sync to another device.
  final String? canonicalUrl;
  final String? title;
  final String? excerpt;

  /// Markdown note body, or null for bookmark formats that only carry a
  /// short selection/excerpt.
  final String? content;
  final String? author;
  final String? siteName;

  /// Absolute or vault-relative source file path when the record came from a
  /// picked local file. The display-only [sourceFile] remains the base name.
  final String? sourcePath;
  final List<String> tags;
  final List<String> collections;

  /// Source column/element/attribute names → normalized semantic fields.
  /// The raw names are retained for import provenance and failure diagnostics.
  final Map<String, String> sourceFields;

  /// Obsidian-style wikilinks extracted from a Markdown note body.
  final List<MarkdownWikilink> wikilinks;

  /// Local images and binary files referenced by a Markdown note body.
  final List<MarkdownAttachmentReference> attachmentReferences;

  /// Time the bookmark was saved / clipped in the source service; maps to
  /// [ClipItem.clippedAt] / [ClipItem.createdAt].
  final DateTime? savedAt;

  /// Article publication date when the export exposes one separately from the
  /// save time; maps to [ClipItem.publishedAt]. Null when absent.
  final DateTime? publishedAt;
}

/// A parsed Obsidian-style `[[target#heading|alias]]` reference. The target is
/// a vault-relative note name/path; this parser does not resolve it against the
/// filesystem because folder imports may not include every linked note.
class MarkdownWikilink {
  const MarkdownWikilink({
    required this.target,
    this.heading,
    this.alias,
  });

  final String target;
  final String? heading;
  final String? alias;

  Map<String, String> toMetadata() => {
        'target': target,
        if (heading != null && heading!.isNotEmpty) 'heading': heading!,
        if (alias != null && alias!.isNotEmpty) 'alias': alias!,
      };
}

/// A local file referenced by a Markdown note. The parser only records the
/// source-relative location and MIME hint; copying bytes into the attachment
/// store is a separate import step because directory access and local blob
/// persistence are platform-dependent.
class MarkdownAttachmentReference {
  const MarkdownAttachmentReference({
    required this.src,
    required this.kind,
    this.alt,
    this.resolvedPath,
    this.mimeType,
  });

  /// Raw reference as written in the note.
  final String src;

  /// Attachment table kind: `image`, `snapshot` or `file`.
  final String kind;
  final String? alt;

  /// Absolute or vault-relative filesystem path when [src] is a local file.
  final String? resolvedPath;
  final String? mimeType;

  Map<String, dynamic> toMetadata() => {
        'src': src,
        'kind': kind,
        if (alt != null && alt!.isNotEmpty) 'alt': alt!,
        if (resolvedPath != null && resolvedPath!.isNotEmpty)
          'resolvedPath': resolvedPath!,
        if (mimeType != null && mimeType!.isNotEmpty) 'mimeType': mimeType!,
      };
}

/// Pair returned by the JSON parser: parsed records and detected format.
class _JsonParse {
  const _JsonParse(this.records, this.format);
  final List<BookmarkRecord> records;
  final String format;
}

/// Minimal parsed Obsidian-style YAML front matter.
class _MarkdownFrontmatter {
  const _MarkdownFrontmatter(this.values, this.sourceFields);

  final Map<String, Object?> values;
  final Map<String, String> sourceFields;
}

class BookmarkImporter {
  BookmarkImporter({Uuid? uuid}) : _uuid = uuid ?? const Uuid();
  final Uuid _uuid;

  /// Parses a picked file's [content] by [fileName] extension and format
  /// sniffing. Unknown text falls back to the generic URL list parser.
  List<ClipItem> parse(
    String content, {
    String? fileName,
    String? sourcePath,
    String userId = 'local-user',
  }) {
    final name = (fileName ?? '').toLowerCase();
    final trimmed = content.trim();
    if (trimmed.isEmpty) return const [];

    if (name.endsWith('.md') || name.endsWith('.markdown')) {
      // A Markdown file without front matter that is mostly a list of links
      // is a bookmark export; preserve the historical one-record-per-link
      // behavior. A prose note (or any note with YAML metadata) is imported
      // as one clip with its full body.
      if (_looksLikeMarkdownLinkList(trimmed)) {
        final records = _parseUrlList(
          trimmed,
          sourcePath: sourcePath,
        );
        return _toItems(records, userId, sourceFormat: 'url-list');
      }
      final note = _parseMarkdownNote(
        trimmed,
        sourcePath: sourcePath,
      );
      return _toItems(
        [note],
        userId,
        sourceFormat: 'markdown-note',
      );
    }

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

  // ---------------------------------------------------------------------------
  // Markdown / Obsidian notes
  // ---------------------------------------------------------------------------

  static final RegExp _markdownLink =
      RegExp(r'\[([^\]]*)\]\((https?://[^)\s]+)\)');
  static final RegExp _markdownImage =
      RegExp(r'!\[([^\]]*)\]\(([^)\s]+)(?:\s+[^)]*)?\)');
  static final RegExp _markdownLinkReference =
      RegExp(r'\[([^\]]*)\]\(([^)\s]+)(?:\s+[^)]*)?\)');
  static final RegExp _obsidianEmbed =
      RegExp(r'!\[\[([^\[\]]+)\]\]');
  static final RegExp _wikilink = RegExp(r'\[\[([^\[\]]+)\]\]');
  static final RegExp _markdownCodeBlock =
      RegExp(r'```.*?```', multiLine: true, dotAll: true);
  static final RegExp _markdownInlineCode = RegExp(r'`[^`\n]*`');

  List<MarkdownWikilink> _extractWikilinks(
    String body, {
    String? sourcePath,
  }) {
    final visibleBody = body
        .replaceAll(_markdownCodeBlock, ' ')
        .replaceAll(_markdownInlineCode, ' ');
    final currentNote = _markdownNoteName(sourcePath);
    final result = <MarkdownWikilink>[];
    final seen = <String>{};

    for (final match in _wikilink.allMatches(visibleBody)) {
      // Obsidian embeds (`![[asset.png]]`) are attachment references, not
      // note-to-note wikilinks.
      if (match.start > 0 &&
          visibleBody.substring(match.start - 1, match.start) == '!') {
        continue;
      }
      final raw = match.group(1)?.trim() ?? '';
      if (raw.isEmpty) continue;

      final parts = raw.split('|');
      final targetPart = parts.first.trim();
      final alias =
          parts.length > 1 ? parts.sublist(1).join('|').trim() : null;
      final hashIndex = targetPart.indexOf('#');
      var target = hashIndex >= 0
          ? targetPart.substring(0, hashIndex).trim()
          : targetPart;
      final heading =
          hashIndex >= 0 ? targetPart.substring(hashIndex + 1).trim() : null;
      if (target.isEmpty) target = currentNote ?? '';
      target = target
          .replaceAll(RegExp(r'\.markdown$', caseSensitive: false), '')
          .replaceAll(RegExp(r'\.md$', caseSensitive: false), '');
      if (target.isEmpty) continue;

      final normalizedHeading =
          heading == null || heading.isEmpty ? null : heading;
      final normalizedAlias = alias == null || alias.isEmpty ? null : alias;
      final dedupeKey =
          [target, normalizedHeading ?? '', normalizedAlias ?? ''].join('\u0000');
      if (!seen.add(dedupeKey)) continue;
      result.add(MarkdownWikilink(
        target: target,
        heading: normalizedHeading,
        alias: normalizedAlias,
      ));
    }
    return List.unmodifiable(result);
  }

  List<MarkdownAttachmentReference> _extractAttachmentReferences(
    String body, {
    String? sourcePath,
  }) {
    final visibleBody = body
        .replaceAll(_markdownCodeBlock, ' ')
        .replaceAll(_markdownInlineCode, ' ');
    final result = <MarkdownAttachmentReference>[];
    final seen = <String>{};

    void addReference(String rawSrc, String? rawAlt) {
      var src = rawSrc.trim();
      if (src.isEmpty) return;
      if (src.startsWith('<') && src.endsWith('>')) {
        src = src.substring(1, src.length - 1);
      }
      if (_isHttp(src) || src.startsWith('//') || src.startsWith('data:')) {
        return;
      }

      final resolvedPath = _resolveLocalAttachmentPath(src, sourcePath);
      if (resolvedPath == null || resolvedPath.isEmpty) return;
      if (!seen.add(resolvedPath)) return;

      final alt = rawAlt?.trim();
      final mimeType = AttachmentPaths.mimeFromExtension(resolvedPath);
      result.add(MarkdownAttachmentReference(
        src: src,
        alt: alt != null && alt.isNotEmpty ? alt : null,
        resolvedPath: resolvedPath,
        mimeType: mimeType,
        kind: AttachmentPaths.kindFromMime(mimeType),
      ));
    }

    for (final match in _markdownImage.allMatches(visibleBody)) {
      addReference(match.group(2) ?? '', match.group(1));
    }

    for (final match in _obsidianEmbed.allMatches(visibleBody)) {
      final raw = match.group(1)?.trim() ?? '';
      if (raw.isEmpty) continue;
      final parts = raw.split('|');
      addReference(parts.first.trim(),
          parts.length > 1 ? parts.sublist(1).join('|').trim() : null);
    }

    for (final match in _markdownLinkReference.allMatches(visibleBody)) {
      // Image syntax is handled by the dedicated regex and deduped by path.
      if (match.start > 0 &&
          visibleBody.substring(match.start - 1, match.start) == '!') {
        continue;
      }
      addReference(match.group(2) ?? '', match.group(1));
    }

    return List.unmodifiable(result);
  }

  String? _resolveLocalAttachmentPath(String rawSrc, String? sourcePath) {
    var path = rawSrc.trim();
    if (path.startsWith('<') && path.endsWith('>')) {
      path = path.substring(1, path.length - 1);
    }

    if (path.startsWith('file://')) {
      final uri = Uri.tryParse(path);
      final filePath = uri?.toFilePath();
      if (filePath == null || filePath.isEmpty) return null;
      path = filePath;
    } else {
      final fragment = path.indexOf('#');
      if (fragment >= 0) path = path.substring(0, fragment);
      final query = path.indexOf('?');
      if (query >= 0) path = path.substring(0, query);
      path = path.replaceAll('\\', '/');
    }
    if (path.isEmpty) return null;

    final isWindowsDrive = RegExp(r'^[a-zA-Z]:/').hasMatch(path);
    if (p.isAbsolute(path) || isWindowsDrive) return p.normalize(path);

    if (sourcePath == null || sourcePath.trim().isEmpty) {
      return p.normalize(path);
    }
    final sourceDir = p.dirname(sourcePath.trim().replaceAll('\\', '/'));
    return p.normalize(p.join(sourceDir, path));
  }

  String? _markdownNoteName(String? sourcePath) {
    if (sourcePath == null || sourcePath.trim().isEmpty) return null;
    final normalized = sourcePath.trim().replaceAll('\\', '/');
    var name =
        normalized.contains('/') ? normalized.split('/').last : normalized;
    name = name
        .replaceAll(RegExp(r'\.markdown$', caseSensitive: false), '')
        .replaceAll(RegExp(r'\.md$', caseSensitive: false), '');
    return name.isEmpty ? null : name;
  }

  String _wikilinkDisplayText(String raw) {
    final parts = raw.split('|');
    final alias = parts.length > 1 ? parts.sublist(1).join('|').trim() : '';
    if (alias.isNotEmpty) return alias;
    var target = parts.first.trim();
    final hashIndex = target.indexOf('#');
    if (hashIndex >= 0) target = target.substring(hashIndex + 1).trim();
    return target
        .replaceAll(RegExp(r'\.markdown$', caseSensitive: false), '')
        .replaceAll(RegExp(r'\.md$', caseSensitive: false), '');
  }

  bool _looksLikeMarkdownLinkList(String text) {
    if (text.startsWith('---')) return false;
    final lines = text
        .split('\n')
        .map((line) => line.trim())
        .where((line) => line.isNotEmpty)
        .toList();
    if (lines.length < 2) return false;

    final linkLine = RegExp(r'https?://|\[[^\]]+\]\(https?://');
    final linkLines = lines.where((line) => linkLine.hasMatch(line)).length;
    return linkLines >= 2 && linkLines * 2 >= lines.length;
  }

  /// Parses a single Markdown note. Obsidian-style YAML front matter is read
  // with a small offline parser; unsupported nested YAML maps are ignored
  // rather than failing the whole file. The note body is preserved as clip
  // content, and a source URL may come from front matter or the first body
  // link. Notes without an HTTP URL use a deterministic local file locator
  // so repeated imports still deduplicate.
  BookmarkRecord _parseMarkdownNote(String text, {String? sourcePath}) {
    var body = text;
    final values = <String, Object?>{};
    final sourceFields = <String, String>{};

    if (text.startsWith('---')) {
      final end = _frontmatterEnd(text);
      if (end != null) {
        final firstNewline = text.indexOf('\n');
        final frontmatter = text.substring(firstNewline + 1, end);
        body = text.substring(end).replaceFirst(RegExp(r'^[^\n]*\n?'), '').trim();
        final parsed = _parseSimpleFrontmatter(frontmatter);
        values
          ..clear()
          ..addAll(parsed.values);
        sourceFields.addAll(parsed.sourceFields);
      }
    }

    final wikilinks = _extractWikilinks(body, sourcePath: sourcePath);
    final attachmentReferences =
        _extractAttachmentReferences(body, sourcePath: sourcePath);
    final explicitUrl = _firstScalarField(values, const [
      'url',
      'link',
      'source',
      'href',
      'originalUrl',
      'original_url',
      'canonicalUrl',
      'canonical_url',
      'website',
    ]);
    final bodyLink = _markdownLink.firstMatch(body)?.group(2)?.trim();
    final localUrl = _localFileUri(sourcePath);
    final contentLocator =
        'local://markdown/${UrlNormalizer.contentHash(body)}';
    final sourceUrl = explicitUrl ?? bodyLink;
    final url = sourceUrl ?? localUrl ?? contentLocator;

    final title = _firstScalarField(values, const [
      'title',
      'name',
      'noteTitle',
      'note_title',
    ]) ?? _markdownHeading(body) ?? _firstMarkdownLine(body);

    final explicitExcerpt = _firstScalarField(values, const [
      'excerpt',
      'summary',
      'description',
      'note',
      'abstract',
    ]);
    var excerpt = explicitExcerpt ?? _markdownExcerpt(body);
    if (excerpt != null && excerpt == title) excerpt = null;

    final tags = _listField(values, const [
      'tag',
      'tags',
      'label',
      'labels',
    ]);
    final collections = _listField(values, const [
      'collection',
      'collections',
      'folder',
      'folders',
      'category',
      'categories',
      'directory',
      'directories',
    ]);
    final author = _firstScalarField(values, const [
      'author',
      'authors',
      'creator',
    ]);
    final siteName = _firstScalarField(values, const [
      'siteName',
      'site_name',
      'site',
      'domain',
      'sourceName',
      'source_name',
    ]);
    final publishedAt = _parseDate(_firstScalarField(values, const [
      'publishedAt',
      'published_at',
      'published',
      'datePublished',
      'date_published',
      'publicationDate',
      'publication_date',
      'date',
    ]));
    final savedAt = _parseDate(_firstScalarField(values, const [
      'createdAt',
      'created_at',
      'created',
      'savedAt',
      'saved_at',
      'saved',
      'added',
      'clippedAt',
      'clipped_at',
      'dateCreated',
      'date_created',
    ]));

    return BookmarkRecord(
      url: url,
      canonicalUrl: sourceUrl ?? contentLocator,
      title: title,
      excerpt: excerpt,
      content: body.trim().isEmpty ? null : body.trim(),
      author: author,
      siteName: siteName ?? (_isHttp(url) ? null : '本地 Markdown'),
      sourcePath: sourcePath,
      tags: tags,
      collections: collections,
      savedAt: savedAt,
      publishedAt: publishedAt,
      sourceFields: sourceFields,
      wikilinks: wikilinks,
      attachmentReferences: attachmentReferences,
    );
  }

  int? _frontmatterEnd(String text) {
    final firstNewline = text.indexOf('\n');
    if (firstNewline < 0) return null;
    final lines = text.split('\n');
    for (var i = 1; i < lines.length; i++) {
      final trimmed = lines[i].trim();
      if (trimmed == '---' || trimmed == '...') {
        return text.indexOf(lines[i], firstNewline);
      }
    }
    return null;
  }

  _MarkdownFrontmatter _parseSimpleFrontmatter(String yaml) {
    final values = <String, Object?>{};
    final sourceFields = <String, String>{};
    final lines = yaml.split('\n');

    for (var i = 0; i < lines.length; i++) {
      final line = lines[i];
      if (line.trim().isEmpty || line.trim().startsWith('#')) continue;
      final match = RegExp(r'^([A-Za-z0-9_-]+)\s*:\s*(.*)$').firstMatch(line);
      if (match == null) continue;

      final key = match.group(1)!;
      final rawValue = match.group(2)!.trim();
      Object? value;
      if (rawValue.isEmpty) {
        final block = <String>[];
        while (i + 1 < lines.length) {
          final next = lines[i + 1];
          if (!next.startsWith(RegExp(r'\s+')) ||
              !next.trim().startsWith('-')) {
            break;
          }
          final item = next.trim().replaceFirst(RegExp(r'^-\s+'), '');
          final parsed = _unquoteYamlScalar(item);
          if (parsed.isNotEmpty) block.add(parsed);
          i++;
        }
        value = block;
      } else if (rawValue.startsWith('[') && rawValue.endsWith(']')) {
        value = _parseYamlFlowList(rawValue);
      } else {
        value = _unquoteYamlScalar(rawValue);
      }

      values[key] = value;
      final semantic = _markdownFieldSemantic(key);
      if (semantic != null) sourceFields[key] = semantic;
    }

    return _MarkdownFrontmatter(values, sourceFields);
  }

  List<String> _parseYamlFlowList(String raw) {
    final inner = raw.substring(1, raw.length - 1);
    final result = <String>[];
    for (final match in RegExp(
      r""""([^"]*)"|'([^']*)'|([^,\[\]]+)""",
    ).allMatches(inner)) {
      final value =
          (match.group(1) ?? match.group(2) ?? match.group(3) ?? '').trim();
      if (value.isNotEmpty) result.add(value);
    }
    return result;
  }

  String _unquoteYamlScalar(String value) {
    var result = value.trim();
    if (result.length >= 2) {
      final first = result[0];
      final last = result[result.length - 1];
      if ((first == '"' && last == '"') ||
          (first == "'" && last == "'")) {
        result = result.substring(1, result.length - 1);
      }
    }
    return result.replaceAll(r'\"', '"').replaceAll(r"\'", "'").trim();
  }

  String? _markdownFieldSemantic(String key) {
    switch (_normalizeFieldName(key)) {
      case 'url':
      case 'link':
      case 'source':
      case 'href':
      case 'originalurl':
      case 'canonicalurl':
      case 'website':
        return 'url';
      case 'title':
      case 'name':
      case 'notetitle':
        return 'title';
      case 'excerpt':
      case 'summary':
      case 'description':
      case 'note':
      case 'abstract':
        return 'excerpt';
      case 'author':
      case 'authors':
      case 'creator':
        return 'author';
      case 'tag':
      case 'tags':
      case 'label':
      case 'labels':
        return 'tag';
      case 'collection':
      case 'collections':
      case 'folder':
      case 'folders':
      case 'category':
      case 'categories':
      case 'directory':
      case 'directories':
        return 'collection';
      case 'createdat':
      case 'created':
      case 'savedat':
      case 'saved':
      case 'added':
      case 'clippedat':
      case 'datecreated':
        return 'savedAt';
      case 'publishedat':
      case 'published':
      case 'datepublished':
      case 'publicationdate':
      case 'date':
        return 'publishedAt';
      case 'sitename':
      case 'site':
      case 'domain':
        return 'siteName';
      default:
        return null;
    }
  }

  String _normalizeFieldName(String key) =>
      key.toLowerCase().replaceAll('_', '').replaceAll('-', '');

  String? _firstScalarField(Map<String, Object?> values, List<String> names) {
    final normalizedNames = names.map(_normalizeFieldName).toSet();
    for (final entry in values.entries) {
      if (!normalizedNames.contains(_normalizeFieldName(entry.key))) continue;
      final value = entry.value;
      if (value is String && value.trim().isNotEmpty) return value.trim();
      if (value is List && value.isNotEmpty) {
        final first = value.first?.toString().trim();
        if (first != null && first.isNotEmpty) return first;
      }
    }
    return null;
  }

  List<String> _listField(Map<String, Object?> values, List<String> names) {
    final normalizedNames = names.map(_normalizeFieldName).toSet();
    final result = <String>[];
    for (final entry in values.entries) {
      if (!normalizedNames.contains(_normalizeFieldName(entry.key))) continue;
      final value = entry.value;
      if (value is List) {
        result.addAll(value.map((item) => item?.toString().trim() ?? ''));
      } else if (value is String) {
        result.addAll(value.split(RegExp(r'[,;，、]')));
      }
    }
    return _dedupe(result.where((item) => item.isNotEmpty).toList());
  }

  String? _markdownHeading(String body) {
    final match = RegExp(
      r'^\s{0,3}#{1,6}\s+(.+)$',
      multiLine: true,
    ).firstMatch(body);
    return match == null ? null : _cleanMarkdownInline(match.group(1)!);
  }

  String? _firstMarkdownLine(String body) {
    for (final raw in body.split('\n')) {
      final line = raw.trim();
      if (line.isEmpty) continue;
      return _cleanMarkdownInline(line);
    }
    return null;
  }

  String? _markdownExcerpt(String body) {
    final paragraphs = body
        .split(RegExp(r'\n\s*\n'))
        .map((block) => block.trim())
        .where((block) => block.isNotEmpty && !block.startsWith('#'));
    if (paragraphs.isEmpty) return null;
    var text = _cleanMarkdownInline(paragraphs.first);
    text = text.replaceAll(RegExp(r'\s+'), ' ').trim();
    if (text.isEmpty) return null;
    return text.length > 240 ? text.substring(0, 240) : text;
  }

  String _cleanMarkdownInline(String input) {
    var text = input
        .replaceAll(RegExp(r'!\[([^\]]*)\]\([^)]*\)'), r'$1')
        .replaceAllMapped(
          RegExp(r'\[([^\]]+)\]\([^)]*\)'),
          (match) => match.group(1)!,
        )
        .replaceAllMapped(
          _wikilink,
          (match) => _wikilinkDisplayText(match.group(1)!),
        )
        .replaceAll(RegExp(r'[`*_~>]+'), ' ')
        .replaceAll(RegExp(r'<[^>]+>'), ' ');
    return text.replaceAll(RegExp(r'\s+'), ' ').trim();
  }

  String? _localFileUri(String? path) {
    if (path == null || path.trim().isEmpty) return null;
    var normalized = path.trim().replaceAll('\\', '/');
    if (normalized.startsWith('file://')) return normalized;
    if (!normalized.startsWith('/')) normalized = '/$normalized';
    return 'file://$normalized';
  }

  List<BookmarkRecord> _parseUrlList(String text, {String? sourcePath}) {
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
          sourcePath: sourcePath,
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
      records.add(BookmarkRecord(
        url: url,
        title: title,
        sourcePath: sourcePath,
      ));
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
      final canonical = UrlNormalizer.canonicalize(
        record.canonicalUrl ?? record.url,
      );
      final savedAt = record.savedAt?.toUtc() ?? now;
      final publishedAt = record.publishedAt?.toUtc();
      final tags = _normalize(record.tags);
      final collections = _normalize(record.collections);
      final content = record.content?.trim();
      final hasContent = content != null && content.isNotEmpty;
      return ClipItem(
        id: _uuid.v4(),
        userId: userId,
        canonicalUrl: canonical,
        url: record.url,
        contentHash: hasContent ? UrlNormalizer.contentHash(content) : null,
        title: (record.title == null || record.title!.isEmpty)
            ? canonical
            : record.title!,
        siteName: _siteName(record.siteName, record.url),
        author: record.author,
        excerpt: record.excerpt?.trim().isEmpty == true ? null : record.excerpt?.trim(),
        content: hasContent ? content : null,
        publishedAt: publishedAt,
        tagIds: tags,
        collectionIds: collections,
        clippedAt: savedAt,
        createdAt: savedAt,
        updatedAt: now,
        metadata: {
          'imported': true,
          'sourceFormat': sourceFormat,
          if (record.sourcePath != null && record.sourcePath!.isNotEmpty)
            'sourcePath': record.sourcePath,
          if (record.sourceFields.isNotEmpty)
            'sourceFields': Map<String, String>.from(record.sourceFields),
          if (record.wikilinks.isNotEmpty)
            'wikilinks':
                record.wikilinks.map((link) => link.toMetadata()).toList(),
          if (record.attachmentReferences.isNotEmpty)
            'attachmentReferences': record.attachmentReferences
                .map((reference) => reference.toMetadata())
                .toList(),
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
    final parsed = DateTime.tryParse(text);
    // A source date without a timezone represents a calendar day, not a
    // local-midnight instant. Keep it stable across device timezones and
    // avoid converting it to the previous UTC day during row serialization.
    if (parsed != null && !text.contains('T') && !text.contains(' ')) {
      return DateTime.utc(parsed.year, parsed.month, parsed.day);
    }
    return parsed;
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
