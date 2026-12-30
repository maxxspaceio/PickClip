import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:flutter/services.dart' show rootBundle;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import '../../data/models/clip_item.dart';

/// Exports the local item library to portable open formats.
class Exporter {
  String toJson(List<ClipItem> items) => jsonEncode(
        items.map((e) {
          final row = e.toRow()
            ..['tags'] = e.tagIds
            ..['collections'] = e.collectionIds;
          return row;
        }).toList(),
      );

  String toMarkdown(List<ClipItem> items) {
    final buffer = StringBuffer('# PickClip Export\n\n');
    for (final item in items) {
      buffer
        ..writeln('## ${item.title}')
        ..writeln()
        ..writeln('---')
        ..writeln('url: ${item.url}')
        ..writeln('site: ${item.siteName ?? ''}')
        ..writeln('author: ${item.author ?? ''}')
        ..writeln('clipped_at: ${item.clippedAt.toIso8601String()}')
        ..writeln('category: ${item.categoryPath ?? ''}')
        ..writeln('tags: ${item.tagIds.join(', ')}')
        ..writeln()
        ..writeln(item.excerpt ?? '')
        ..writeln()
        ..writeln(item.content ?? '')
        ..writeln('\n');
    }
    return buffer.toString();
  }

  String toCsv(List<ClipItem> items) {
    final rows = <String>[
      'title,url,site,author,category,collections,tags,clipped_at,excerpt',
    ];
    String esc(String? v) =>
        '"${(v ?? '').replaceAll('"', '""')}"';
    for (final e in items) {
      rows.add([
        esc(e.title),
        esc(e.url),
        esc(e.siteName),
        esc(e.author),
        esc(e.categoryPath),
        esc(e.collectionIds.join(';')),
        esc(e.tagIds.join(';')),
        esc(e.clippedAt.toIso8601String()),
        esc(e.excerpt),
      ].join(','));
    }
    return rows.join('\n');
  }

  /// Standalone HTML archive: each item rendered as a readable article with
  /// title link, metadata, excerpt and body. All user content is escaped so
  /// the exported file cannot inject markup.
  String toHtml(List<ClipItem> items) {
    final buffer = StringBuffer()
      ..writeln('<!DOCTYPE html>')
      ..writeln('<html lang="zh-CN">')
      ..writeln('<head>')
      ..writeln('<meta charset="utf-8">')
      ..writeln('<meta name="viewport" content="width=device-width, initial-scale=1">')
      ..writeln('<title>PickClip 剪藏存档</title>')
      ..writeln('<style>')
      ..writeln('body{font-family:-apple-system,"Segoe UI",Roboto,"PingFang SC","Microsoft YaHei",sans-serif;max-width:760px;margin:0 auto;padding:24px;line-height:1.7;color:#1f2937;background:#f9fafb;}')
      ..writeln('h1{font-size:22px;}')
      ..writeln('article{background:#fff;border:1px solid #e5e7eb;border-radius:12px;padding:20px 24px;margin:16px 0;}')
      ..writeln('h2{font-size:18px;margin:0 0 8px;}')
      ..writeln('h2 a{color:#0e7490;text-decoration:none;}')
      ..writeln('.meta{font-size:13px;color:#6b7280;margin-bottom:12px;}')
      ..writeln('.excerpt{background:#f0f9ff;border-left:3px solid #0ea5e9;padding:8px 12px;margin:12px 0;color:#334155;}')
      ..writeln('.body p{margin:8px 0;}')
      ..writeln('.tags{margin-top:10px;font-size:13px;color:#0e7490;}')
      ..writeln('</style>')
      ..writeln('</head>')
      ..writeln('<body>')
      ..writeln('<h1>PickClip 剪藏存档</h1>')
      ..writeln('<p class="meta">共 ${items.length} 条 · 导出时间 ${DateTime.now().toIso8601String()}</p>');

    for (final item in items) {
      final title = _esc(item.title.isEmpty ? '未命名' : item.title);
      final href = _safeUrl(item.url);
      final titleLink = href == null
          ? title
          : '<a href="$href" target="_blank" rel="noopener noreferrer">$title</a>';
      final meta = [
        if (item.siteName != null && item.siteName!.isNotEmpty) _esc(item.siteName!),
        if (item.author != null && item.author!.isNotEmpty) '作者：${_esc(item.author!)}',
        '剪藏于 ${item.clippedAt.toLocal().toIso8601String()}',
        if (item.categoryPath != null && item.categoryPath!.isNotEmpty)
          '分类：${_esc(item.categoryPath!)}',
      ].join(' · ');
      final tags = item.tagIds.where((t) => t.isNotEmpty).map(_esc).join('、');

      buffer
        ..writeln('<article>')
        ..writeln('<h2>$titleLink</h2>')
        ..writeln('<div class="meta">$meta</div>');
      if (item.excerpt != null && item.excerpt!.trim().isNotEmpty) {
        buffer.writeln('<blockquote class="excerpt">${_esc(item.excerpt!)}</blockquote>');
      }
      buffer.writeln('<div class="body">${_renderBody(item.content ?? '')}</div>');
      if (tags.isNotEmpty) {
        buffer.writeln('<div class="tags">标签：$tags</div>');
      }
      buffer.writeln('</article>');
    }

    buffer
      ..writeln('</body>')
      ..writeln('</html>');
    return buffer.toString();
  }

  /// Escapes HTML special characters in user-supplied text.
  String _esc(String s) => htmlEscape.convert(s);

  /// Only allow http/https URLs in href; otherwise return null so the title
  /// renders as plain text instead of a javascript: or data: link. Escapes
  /// only attribute-sensitive characters (& and ") so slashes stay intact.
  String? _safeUrl(String url) {
    final u = url.trim();
    final parsed = Uri.tryParse(u);
    if (parsed == null) return null;
    if (parsed.scheme != 'http' && parsed.scheme != 'https') return null;
    return u.replaceAll('&', '&amp;').replaceAll('"', '&quot;');
  }

  /// Renders plain text / Markdown-ish body into escaped paragraphs,
  /// preserving blank-line paragraph breaks and single newlines.
  String _renderBody(String raw) {
    final blocks = raw.split(RegExp(r'\n\s*\n'));
    final out = <String>[];
    for (final block in blocks) {
      final text = block.trim();
      if (text.isEmpty) continue;
      final html = _esc(text).replaceAll('\n', '<br>');
      out.add('<p>$html</p>');
    }
    return out.join();
  }

  /// Build a PDF document for the given items. [fontBytes] is an optional
  /// TTF font used for CJK glyphs; when omitted, Helvetica is used (Latin
  /// only). The app bundles a subset Noto Sans SC font and passes it here.
  Future<Uint8List> toPdfBytes(List<ClipItem> items, {Uint8List? fontBytes}) async {
    final font = fontBytes == null
        ? null
        : pw.Font.ttf(ByteData.sublistView(fontBytes));
    // When no CJK font is supplied, use Latin-only labels so the document
    // still builds; production always passes the bundled font.
    final cjk = font != null;
    pw.TextStyle style(double size, {pw.FontWeight? weight, PdfColor? color}) =>
        pw.TextStyle(font: font, fontSize: size, fontWeight: weight, color: color);

    final doc = pw.Document();
    final children = <pw.Widget>[
      pw.Text(
        cjk ? 'PickClip 剪藏存档' : 'PickClip Clipping Archive',
        style: style(22, weight: pw.FontWeight.bold),
      ),
      pw.Text(
        cjk
            ? '共 ${items.length} 条 · 导出时间 ${DateTime.now().toIso8601String()}'
            : '${items.length} items · exported ${DateTime.now().toIso8601String()}',
        style: style(10, color: PdfColors.grey700),
      ),
      pw.SizedBox(height: 12),
    ];

    for (final item in items) {
      final title = item.title.isEmpty ? (cjk ? '未命名' : 'Untitled') : item.title;
      final meta = [
        if (item.siteName != null && item.siteName!.isNotEmpty) item.siteName!,
        if (item.author != null && item.author!.isNotEmpty)
          cjk ? '作者：${item.author!}' : 'Author: ${item.author!}',
        cjk
            ? '剪藏于 ${item.clippedAt.toLocal().toIso8601String()}'
            : 'Clipped: ${item.clippedAt.toLocal().toIso8601String()}',
        if (item.categoryPath != null && item.categoryPath!.isNotEmpty)
          cjk ? '分类：${item.categoryPath!}' : 'Category: ${item.categoryPath!}',
        if (item.url.isNotEmpty) item.url,
      ].join(' · ');
      final tags = item.tagIds.where((t) => t.isNotEmpty).join('、');

      children
        ..add(pw.Paragraph(
          text: title,
          style: style(16, weight: pw.FontWeight.bold, color: PdfColors.cyan900),
        ))
        ..add(pw.Text(meta, style: style(9, color: PdfColors.grey600)));

      if (item.excerpt != null && item.excerpt!.trim().isNotEmpty) {
        children.add(pw.Paragraph(
          text: item.excerpt!,
          style: style(11, color: PdfColors.blueGrey800),
        ));
      }

      for (final block in _pdfParagraphs(item.content ?? '')) {
        children.add(pw.Paragraph(text: block, style: style(11)));
      }

      if (tags.isNotEmpty) {
        children.add(pw.Text(
          cjk ? '标签：$tags' : 'Tags: $tags',
          style: style(10, color: PdfColors.cyan800),
        ));
      }
      children.add(pw.Divider(height: 18));
    }

    doc.addPage(pw.MultiPage(
      pageFormat: PdfPageFormat.a4,
      margin: const pw.EdgeInsets.all(32),
      build: (context) => children,
    ));
    return doc.save();
  }

  /// Splits raw body into non-empty paragraphs on blank lines, matching the
  /// HTML renderer's paragraph splitting.
  List<String> _pdfParagraphs(String raw) {
    final out = <String>[];
    for (final block in raw.split(RegExp(r'\n\s*\n'))) {
      final text = block.trim();
      if (text.isNotEmpty) out.add(text);
    }
    return out;
  }

  Future<File> exportToFile(List<ClipItem> items, String format) async {
    final dir = await getApplicationDocumentsDirectory();
    final outDir = Directory(p.join(dir.path, 'exports'));
    if (!await outDir.exists()) await outDir.create(recursive: true);

    final now = DateTime.now().toIso8601String().replaceAll(':', '-');
    final String content;
    final String ext;
    switch (format) {
      case 'markdown':
        content = toMarkdown(items);
        ext = 'md';
      case 'csv':
        content = toCsv(items);
        ext = 'csv';
      case 'html':
        content = toHtml(items);
        ext = 'html';
      case 'pdf':
        final fontData = await rootBundle.load('assets/fonts/NotoSansSC-Regular.ttf');
        final bytes = await toPdfBytes(items, fontBytes: fontData.buffer.asUint8List());
        final file = File(p.join(outDir.path, 'pickclip-$now.pdf'));
        await file.writeAsBytes(bytes);
        return file;
      case 'json':
      default:
        content = toJson(items);
        ext = 'json';
    }
    final file = File(p.join(outDir.path, 'pickclip-$now.$ext'));
    await file.writeAsString(content);
    return file;
  }
}
