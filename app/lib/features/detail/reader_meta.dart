import 'package:material_ui/material_ui.dart';

import '../../core/utils/clip_format.dart';
import '../../core/utils/url_normalizer.dart';
import '../../data/models/clip_item.dart';
import 'reader_layout.dart';

/// One provenance / reading-metadata entry shown in the reader meta row.
///
/// [label] and [value] are split so the layout can render a labeled segment
/// (icon + `label：value`) while unit tests assert the structured fields
/// directly instead of parsing a joined display string.
class ReaderMetaEntry {
  const ReaderMetaEntry({
    required this.label,
    required this.value,
    this.icon,
  });

  final String label;
  final String value;
  final IconData? icon;

  /// Joined display text used by the reader row; exposed for convenience.
  String get display => '$label：$value';

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is ReaderMetaEntry &&
          label == other.label &&
          value == other.value &&
          icon == other.icon;

  @override
  int get hashCode => Object.hash(label, value, icon);
}

/// Pure helpers for the reader's provenance metadata: word count, reading
/// minutes and the ordered list of meta entries. Kept free of widget state so
/// the rules can be unit tested independently of the detail page.
class ReaderMeta {
  const ReaderMeta._();

  /// Word count: prefer the stored value; otherwise count non-whitespace chars
  /// in the body content.
  static int wordCountOf(ClipItem item) {
    if (item.wordCount != null && item.wordCount! > 0) return item.wordCount!;
    final text = item.content ?? '';
    return text.replaceAll(RegExp(r'\s'), '').length;
  }

  /// True when the item carries non-empty body content after trimming.
  static bool hasBodyContent(ClipItem item) =>
      (item.content ?? '').trim().isNotEmpty;

  /// Reading minutes: prefer the stored value; otherwise estimate ~400 CJK
  /// chars per minute, clamped to a 1–999 minute range. An item without body
  /// content reports 0 minutes instead of a misleading one-minute estimate.
  static int readingMinutesOf(ClipItem item) {
    if (item.readingMinutes != null && item.readingMinutes! > 0) {
      return item.readingMinutes!;
    }
    final count = wordCountOf(item);
    if (count == 0) return 0;
    return (count / 400).ceil().clamp(1, 999);
  }

  /// Collapses internal line breaks and runs of whitespace into one space so
  /// a provenance value stays on a single meta row.
  static String _oneLine(String value) =>
      value.trim().replaceAll(RegExp(r'\s+'), ' ');

  /// Display name for the source provenance entry: the trimmed stored site
  /// name when present, otherwise the URL host with any `www.` prefix
  /// removed. Returns an empty string when neither can provide a value.
  static String sourceLabel(ClipItem item) {
    final site = _oneLine(item.siteName ?? '');
    if (site.isNotEmpty) return site;
    return UrlNormalizer.hostOf(item.url);
  }

  /// Summary / description text for list tiles and the reader card: the
  /// trimmed AI excerpt when present, otherwise the first non-empty body
  /// paragraph truncated to [maxChars]; empty when neither provides content.
  static String summaryExcerpt(ClipItem item, {int maxChars = 160}) {
    final excerpt = (item.excerpt ?? '').trim();
    if (excerpt.isNotEmpty) return excerpt;

    final paragraphs = ReaderLayout.split(item.content ?? '');
    if (paragraphs.isEmpty) return '';
    final lead = paragraphs.first.text;
    if (lead.length <= maxChars) return lead;
    return '${lead.substring(0, maxChars).trimRight()}…';
  }

  /// Non-empty trimmed lines of the AI excerpt/description, split on line
  /// breaks. Used by the summary card so multi-line excerpts render as clean
  /// wrapped bullets and blank lines collapse instead of showing gaps.
  static List<String> excerptLines(String? excerpt) {
    return (excerpt ?? '')
        .split('\n')
        .map((line) => line.trim())
        .where((line) => line.isNotEmpty)
        .toList();
  }

  /// Local `yyyy-MM-dd HH:mm` timestamp for the publish-date meta entry.
  static String fullDate(DateTime value) {
    final local = value.toLocal();
    String two(int n) => n.toString().padLeft(2, '0');
    return '${local.year}-${two(local.month)}-${two(local.day)} '
        '${two(local.hour)}:${two(local.minute)}';
  }

  /// YAML frontmatter block rendered at the end of the reader body. Kept as a
  /// pure helper so the emitted keys, escaping and optional-field rules can be
  /// unit tested without pumping the detail page. The publish date line is
  /// emitted only when [ClipItem.publishedAt] is present.
  static String frontmatter(ClipItem item) {
    String quote(String? v) =>
        '"${(v ?? '').replaceAll('"', '\\"')}"';
    final lines = <String>[
      '---',
      'title: ${quote(item.title)}',
      'source: ${quote(item.url)}',
    ];
    final author = item.author?.trim();
    if (author != null && author.isNotEmpty) {
      lines.add('author: ${quote(author)}');
    }
    final category = item.categoryPath?.trim();
    if (category != null && category.isNotEmpty) {
      lines.add('category: ${quote(category)}');
    }
    if (item.tagIds.isNotEmpty) {
      lines.add('tags: [${item.tagIds.map(quote).join(', ')}]');
    }
    if (item.publishedAt != null) {
      lines.add('published_at: "${fullDate(item.publishedAt!)}"');
    }
    lines.add('clipped_at: "${fullDate(item.clippedAt)}"');
    lines.add('---');
    return lines.join('\n');
  }

  /// Ordered provenance entries for the reader meta row. Optional fields
  /// (author, publish date) are omitted when blank; clipped time, word count
  /// and reading minutes are always present.
  static List<ReaderMetaEntry> provenanceEntries(ClipItem item) {
    final entries = <ReaderMetaEntry>[];

    final source = sourceLabel(item);
    if (source.isNotEmpty) {
      entries.add(ReaderMetaEntry(
        label: '来源',
        value: source,
        icon: Icons.public,
      ));
    }

    final author = _oneLine(item.author ?? '');
    if (author.isNotEmpty) {
      entries.add(ReaderMetaEntry(
        label: '作者',
        value: author,
        icon: Icons.person_outline,
      ));
    }

    final published = item.publishedAt;
    if (published != null) {
      entries.add(ReaderMetaEntry(
        label: '发布于',
        value: fullDate(published),
        icon: Icons.calendar_today_outlined,
      ));
    }

    entries.add(ReaderMetaEntry(
      label: '剪藏于',
      value: formatClipTime(item.clippedAt),
      icon: Icons.history,
    ));
    entries.add(ReaderMetaEntry(
      label: '字数',
      value: '${wordCountOf(item)} 字',
      icon: Icons.short_text_outlined,
    ));
    final minutes = readingMinutesOf(item);
    if (minutes > 0) {
      entries.add(ReaderMetaEntry(
        label: '阅读时长',
        value: '约 $minutes 分钟',
        icon: Icons.timer_outlined,
      ));
    }
    return entries;
  }
}
