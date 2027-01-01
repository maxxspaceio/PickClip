import 'package:material_ui/material_ui.dart';
import 'package:flutter/gestures.dart';

import '../../data/models/clip_item.dart';
import '../../services/import_export/wikilink_resolver.dart';
import '../../app/ui/pick_components.dart';
import 'highlight_selection.dart';
import 'reader_layout.dart';

/// A resolved or unresolved Obsidian-style link shown in the reader.
class ReaderWikilink {
  const ReaderWikilink({
    required this.target,
    this.heading,
    this.alias,
    this.status = 'unresolved',
    this.resolvedItemId,
    this.candidateItemIds = const [],
  });

  factory ReaderWikilink.fromMetadata(Map<dynamic, dynamic> metadata) {
    final target = metadata['target']?.toString().trim() ?? '';
    final heading = metadata['heading']?.toString().trim();
    final alias = metadata['alias']?.toString().trim();
    final status = metadata['resolutionStatus']?.toString() ?? 'unresolved';
    final resolvedId = metadata['resolvedItemId']?.toString();
    final candidates = (metadata['candidateItemIds'] as List?)
            ?.map((id) => id.toString())
            .where((id) => id.isNotEmpty)
            .toList() ??
        const <String>[];

    return ReaderWikilink(
      target: target,
      heading: heading == null || heading.isEmpty ? null : heading,
      alias: alias == null || alias.isEmpty ? null : alias,
      status: status,
      resolvedItemId: resolvedId,
      candidateItemIds: candidates,
    );
  }

  final String target;
  final String? heading;
  final String? alias;
  final String status;
  final String? resolvedItemId;
  final List<String> candidateItemIds;

  bool get isResolved =>
      status == 'resolved' &&
      resolvedItemId != null &&
      resolvedItemId!.isNotEmpty;

  bool get isAmbiguous => status == 'ambiguous' && candidateItemIds.isNotEmpty;

  String get displayLabel {
    final alias = this.alias;
    if (alias != null && alias.isNotEmpty) return alias;
    return target;
  }

  String get targetKey => WikilinkReaderModel.normalizeTarget(target);
}

/// Parsed `[[target#heading|alias]]` occurrence inside rendered body text.
class ReaderWikilinkMatch {
  const ReaderWikilinkMatch({
    required this.start,
    required this.end,
    required this.raw,
    required this.target,
    this.heading,
    this.alias,
  });

  final int start;
  final int end;
  final String raw;
  final String target;
  final String? heading;
  final String? alias;
}

/// Resolved link metadata plus body-occurrence lookup.
class WikilinkReaderModel {
  const WikilinkReaderModel({required this.links});

  factory WikilinkReaderModel.fromItem(
    ClipItem item,
    Iterable<ClipItem> vault,
  ) {
    final resolved = const WikilinkResolver().resolveItem(item, vault);
    final links = resolved
        .whereType<Map>()
        .map(ReaderWikilink.fromMetadata)
        .where((link) => link.target.isNotEmpty)
        .toList();
    return WikilinkReaderModel(links: List.unmodifiable(links));
  }

  final List<ReaderWikilink> links;

  bool get isEmpty => links.isEmpty;

  static String normalizeTarget(String target) {
    var normalized = WikilinkResolver.normalizePath(target.trim());
    normalized = WikilinkResolver.stripNoteExtension(normalized);
    return normalized.toLowerCase();
  }

  /// Finds persisted resolution for a body occurrence. Heading is preferred
  /// because the same note can be linked to different sections; alias does not
  /// affect target resolution.
  ReaderWikilink? forOccurrence(ReaderWikilinkMatch occurrence) {
    final key = normalizeTarget(occurrence.target);
    ReaderWikilink? headingMatch;
    ReaderWikilink? targetMatch;

    for (final link in links) {
      if (link.targetKey != key) continue;
      targetMatch ??= link;
      if (link.heading == occurrence.heading) {
        headingMatch = link;
        break;
      }
    }
    return headingMatch ?? targetMatch;
  }
}

/// Parses visible wikilinks while preserving original character offsets.
class WikilinkBodyParser {
  const WikilinkBodyParser._();

  static final RegExp _codeBlock =
      RegExp(r'```.*?```', multiLine: true, dotAll: true);
  static final RegExp _inlineCode = RegExp(r'`[^`\n]*`');
  static final RegExp _wikilink = RegExp(r'\[\[([^\[\]]+)\]\]');

  static List<ReaderWikilinkMatch> parse(String content) {
    if (content.isEmpty) return const [];

    // Replace code contents with spaces so match offsets remain valid.
    final visible = content
        .replaceAllMapped(
          _codeBlock,
          (match) => ' ' * (match.group(0)?.length ?? 0),
        )
        .replaceAllMapped(
          _inlineCode,
          (match) => ' ' * (match.group(0)?.length ?? 0),
        );

    final result = <ReaderWikilinkMatch>[];
    for (final match in _wikilink.allMatches(visible)) {
      // Embedded assets use `![[...]]` and are attachment references.
      if (match.start > 0 && visible.substring(match.start - 1, match.start) == '!') {
        continue;
      }

      final raw = match.group(0) ?? '';
      final inner = match.group(1)?.trim() ?? '';
      if (inner.isEmpty) continue;

      final parts = inner.split('|');
      final targetPart = parts.first.trim();
      final alias = parts.length > 1 ? parts.sublist(1).join('|').trim() : null;
      final hashIndex = targetPart.indexOf('#');
      final target = hashIndex >= 0
          ? targetPart.substring(0, hashIndex).trim()
          : targetPart;
      final heading = hashIndex >= 0
          ? targetPart.substring(hashIndex + 1).trim()
          : null;
      if (target.isEmpty) continue;

      result.add(ReaderWikilinkMatch(
        start: match.start,
        end: match.end,
        raw: raw,
        target: target,
        heading: heading == null || heading.isEmpty ? null : heading,
        alias: alias == null || alias.isEmpty ? null : alias,
      ));
    }
    return List.unmodifiable(result);
  }
}

/// Renders reader paragraphs with saved highlights and tappable resolved
/// wikilinks. Link recognizers are owned by this state so they are disposed.
class WikilinkBodyText extends StatefulWidget {
  const WikilinkBodyText({
    super.key,
    required this.content,
    required this.highlights,
    required this.model,
    required this.itemsById,
    this.onOpenItem,
  });

  final String content;
  final List<HighlightMatch> highlights;
  final WikilinkReaderModel model;
  final Map<String, ClipItem> itemsById;
  final ValueChanged<String>? onOpenItem;

  @override
  State<WikilinkBodyText> createState() => _WikilinkBodyTextState();
}

class _WikilinkBodyTextState extends State<WikilinkBodyText> {
  final List<TapGestureRecognizer> _recognizers = [];

  @override
  void dispose() {
    for (final recognizer in _recognizers) {
      recognizer.dispose();
    }
    super.dispose();
  }

  void _resetRecognizers() {
    for (final recognizer in _recognizers) {
      recognizer.dispose();
    }
    _recognizers.clear();
  }

  @override
  Widget build(BuildContext context) {
    _resetRecognizers();
    final paragraphs = ReaderLayout.split(widget.content);
    final children = <Widget>[];

    for (var i = 0; i < paragraphs.length; i++) {
      final paragraph = paragraphs[i];
      final localMatches = <HighlightMatch>[];
      for (final match in widget.highlights) {
        if (match.start < paragraph.blockStart ||
            match.end > paragraph.blockEnd) {
          continue;
        }
        final localStart =
            (match.start - paragraph.textStart).clamp(0, paragraph.text.length);
        final localEnd = (match.end - paragraph.textStart)
            .clamp(localStart, paragraph.text.length);
        localMatches.add(HighlightMatch(
          start: localStart,
          end: localEnd,
          quote: match.quote,
          color: match.color,
        ));
      }

      final spans = _buildParagraphSpans(
        paragraph.text,
        localMatches,
        WikilinkBodyParser.parse(paragraph.text),
      );

      children.add(Padding(
        padding: EdgeInsets.only(top: i == 0 ? 0 : AppSpacing.md),
        child: Text.rich(
          TextSpan(children: spans),
          style: AppTextStyles.bodyLg,
        ),
      ));
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: children,
    );
  }

  List<InlineSpan> _buildParagraphSpans(
    String text,
    List<HighlightMatch> highlights,
    List<ReaderWikilinkMatch> links,
  ) {
    final boundaries = <int>{0, text.length};
    for (final match in highlights) {
      boundaries.add(match.start.clamp(0, text.length));
      boundaries.add(match.end.clamp(0, text.length));
    }
    for (final link in links) {
      boundaries.add(link.start.clamp(0, text.length));
      boundaries.add(link.end.clamp(0, text.length));
    }
    final points = boundaries.toList()..sort();

    final spans = <InlineSpan>[];
    for (var i = 0; i < points.length - 1; i++) {
      final start = points[i];
      final end = points[i + 1];
      if (end <= start) continue;

      final link = _activeLink(links, start, end);
      if (link != null) {
        // Boundaries inside a link are generated by highlights. Emit the
        // visible alias/label once and skip the raw `[[...]]` syntax pieces.
        if (start != link.start) continue;

        final resolved = widget.model.forOccurrence(link);
        final resolvedItemAvailable = resolved?.resolvedItemId != null &&
            widget.itemsById.containsKey(resolved!.resolvedItemId);
        final canOpen = widget.onOpenItem != null &&
            resolved?.isResolved == true &&
            resolvedItemAvailable;
        final highlight = _highlightOverlapping(
          highlights,
          link.start,
          link.end,
        );
        final linkColor = canOpen
            ? AppColors.primary
            : (resolved?.isAmbiguous == true
                ? AppColors.tertiary
                : AppColors.onSurfaceVariant);

        TapGestureRecognizer? recognizer;
        if (canOpen) {
          final itemId = resolved.resolvedItemId!;
          recognizer = TapGestureRecognizer()
            ..onTap = () => widget.onOpenItem!(itemId);
          _recognizers.add(recognizer);
        }

        spans.add(TextSpan(
          text: resolved?.displayLabel ??
              link.alias ??
              link.target,
          recognizer: recognizer,
          style: AppTextStyles.bodyLg.copyWith(
            background: highlight == null
                ? null
                : (Paint()..color = _highlightColor(highlight.color)),
            color: linkColor,
            decoration: TextDecoration.underline,
            decorationColor: linkColor,
          ),
        ));
        continue;
      }

      final highlight = _activeHighlight(highlights, start, end);
      spans.add(TextSpan(
        text: text.substring(start, end),
        style: AppTextStyles.bodyLg.copyWith(
          background: highlight == null
              ? null
              : (Paint()..color = _highlightColor(highlight.color)),
        ),
      ));
    }
    return spans;
  }

  HighlightMatch? _activeHighlight(
    List<HighlightMatch> matches,
    int start,
    int end,
  ) {
    for (final match in matches) {
      if (match.start <= start && match.end >= end) return match;
    }
    return null;
  }

  HighlightMatch? _highlightOverlapping(
    List<HighlightMatch> matches,
    int start,
    int end,
  ) {
    for (final match in matches) {
      if (match.start < end && match.end > start) return match;
    }
    return null;
  }

  ReaderWikilinkMatch? _activeLink(
    List<ReaderWikilinkMatch> links,
    int start,
    int end,
  ) {
    for (final link in links) {
      if (link.start <= start && link.end >= end) return link;
    }
    return null;
  }

  Color _highlightColor(String? color) {
    switch (color) {
      case 'blue':
        return const Color(0xFFD6EAF8);
      case 'green':
        return const Color(0xFFD5F5E3);
      case 'pink':
        return const Color(0xFFFADBD8);
      case 'yellow':
      default:
        return const Color(0xFFFFF3CD);
    }
  }
}

/// Compact related-note list rendered after the reader body.
class WikilinkRelatedNotes extends StatelessWidget {
  const WikilinkRelatedNotes({
    super.key,
    required this.model,
    required this.itemsById,
    this.onOpenItem,
  });

  final WikilinkReaderModel model;
  final Map<String, ClipItem> itemsById;
  final ValueChanged<String>? onOpenItem;

  @override
  Widget build(BuildContext context) {
    if (model.isEmpty) return const SizedBox.shrink();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _SectionHeader(label: '关联笔记', count: model.links.length),
        const SizedBox(height: AppSpacing.sm),
        for (final link in model.links)
          _RelatedLinkTile(
            link: link,
            targetItem:
                link.isResolved ? itemsById[link.resolvedItemId] : null,
            candidateItems: link.candidateItemIds
                .map((id) => itemsById[id])
                .whereType<ClipItem>()
                .toList(),
            onOpenItem: onOpenItem,
          ),
      ],
    );
  }
}

class _SectionHeader extends StatelessWidget {
  const _SectionHeader({required this.label, required this.count});

  final String label;
  final int count;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Text(label, style: AppTextStyles.titleSm),
        const SizedBox(width: AppSpacing.xs),
        Text('$count',
            style: AppTextStyles.bodySm
                .copyWith(color: AppColors.onSurfaceVariant)),
      ],
    );
  }
}

class _RelatedLinkTile extends StatelessWidget {
  const _RelatedLinkTile({
    required this.link,
    required this.targetItem,
    required this.candidateItems,
    required this.onOpenItem,
  });

  final ReaderWikilink link;
  final ClipItem? targetItem;
  final List<ClipItem> candidateItems;
  final ValueChanged<String>? onOpenItem;

  @override
  Widget build(BuildContext context) {
    if (link.isResolved && targetItem != null) {
      return InkWell(
        key: ValueKey('wikilink-related-${targetItem!.id}'),
        onTap: onOpenItem == null
            ? null
            : () => onOpenItem!(targetItem!.id),
        borderRadius: BorderRadius.circular(AppRadius.md),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: AppSpacing.xs),
          child: Row(
            children: [
              const Icon(Icons.note_outlined, size: 20),
              const SizedBox(width: AppSpacing.sm),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      targetItem!.title.isEmpty
                          ? link.displayLabel
                          : targetItem!.title,
                      style: AppTextStyles.bodyMd,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    const SizedBox(height: 2),
                    Text(
                      _sourceSubtitle(),
                      style: AppTextStyles.bodySm
                          .copyWith(color: AppColors.onSurfaceVariant),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ],
                ),
              ),
              const Icon(Icons.chevron_right, size: 20),
            ],
          ),
        ),
      );
    }

    if (link.isResolved && targetItem == null) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: AppSpacing.xs),
        child: Row(
          children: [
            Icon(Icons.link_off,
                size: 20, color: AppColors.onSurfaceVariant),
            const SizedBox(width: AppSpacing.sm),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    link.displayLabel,
                    style: AppTextStyles.bodyMd
                        .copyWith(color: AppColors.onSurfaceVariant),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  const SizedBox(height: 2),
                  Text(
                    '目标笔记不可用或已删除',
                    style: AppTextStyles.bodySm
                        .copyWith(color: AppColors.onSurfaceVariant),
                  ),
                ],
              ),
            ),
          ],
        ),
      );
    }

    if (link.isAmbiguous) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: AppSpacing.xs),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Icon(Icons.account_tree_outlined, size: 20),
                const SizedBox(width: AppSpacing.sm),
                Expanded(
                  child: Text(
                    '${link.displayLabel} · ${link.candidateItemIds.length} 个匹配',
                    style: AppTextStyles.bodyMd,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ],
            ),
            const SizedBox(height: AppSpacing.xs),
            Wrap(
              spacing: AppSpacing.sm,
              runSpacing: AppSpacing.xs,
              children: [
                for (final item in candidateItems)
                  ActionChip(
                    key: ValueKey('wikilink-candidate-${item.id}'),
                    label: Text(
                      item.title.isEmpty ? link.target : item.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    onPressed: onOpenItem == null
                        ? null
                        : () => onOpenItem!(item.id),
                  ),
              ],
            ),
          ],
        ),
      );
    }

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: AppSpacing.xs),
      child: Row(
        children: [
          Icon(Icons.link_off,
              size: 20, color: AppColors.onSurfaceVariant),
          const SizedBox(width: AppSpacing.sm),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  link.displayLabel,
                  style: AppTextStyles.bodyMd
                      .copyWith(color: AppColors.onSurfaceVariant),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                const SizedBox(height: 2),
                Text(
                  '未找到关联笔记',
                  style: AppTextStyles.bodySm
                      .copyWith(color: AppColors.onSurfaceVariant),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  String _sourceSubtitle() {
    final heading = link.heading;
    if (heading != null && heading.isNotEmpty) {
      return '来自 [[${link.target}#$heading]]';
    }
    return '来自 [[${link.target}]]';
  }
}
