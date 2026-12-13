import 'dart:convert';
import 'dart:io';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import '../../data/models/clip_item.dart';

/// Exports the local item library to portable open formats.
class Exporter {
  String toJson(List<ClipItem> items) =>
      jsonEncode(items.map((e) => e.toRow()).toList());

  String toMarkdown(List<ClipItem> items) {
    final buffer = StringBuffer('# Weaveclip Export\n\n');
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
      'title,url,site,author,category,tags,clipped_at,excerpt',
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
        esc(e.tagIds.join(';')),
        esc(e.clippedAt.toIso8601String()),
        esc(e.excerpt),
      ].join(','));
    }
    return rows.join('\n');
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
      case 'json':
      default:
        content = toJson(items);
        ext = 'json';
    }
    final file = File(p.join(outDir.path, 'weaveclip-$now.$ext'));
    await file.writeAsString(content);
    return file;
  }
}
