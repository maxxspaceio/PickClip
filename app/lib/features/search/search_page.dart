import 'package:material_ui/material_ui.dart';
import 'package:go_router/go_router.dart';

import '../../app/ui/pick_components.dart';
import '../../core/utils/clip_format.dart';
import '../../data/models/clip_item.dart';
import '../../state/clip_store.dart';

/// Independent global search screen: hybrid keyword + semantic results,
/// grouped by AI category, with a source-platform filter row and Stitch
/// result-card styling per `docs/stitch_ui/_3/code.html`.
class SearchPage extends StatefulWidget {
  const SearchPage({super.key, required this.store});

  final ClipStore store;

  /// Exact-match mode: keeps only items whose title, excerpt, body or a tag
  /// contains the query verbatim (case-insensitive). Hybrid mode keeps the
  /// store's merged keyword + semantic results. Exposed for unit testing.
  static List<ClipItem> exactMatch(List<ClipItem> items, String query) {
    final q = query.trim().toLowerCase();
    if (q.isEmpty) return items;
    bool hits(ClipItem item) => [
      item.title,
      item.excerpt ?? '',
      item.content ?? '',
      ...item.tagIds,
    ].any((field) => field.toLowerCase().contains(q));
    return items.where(hits).toList();
  }

  /// Groups active items by their AI category path; uncategorized items go
  /// to [fallbackKey]. Named groups are returned in A–Z order and the
  /// fallback group always comes last. Exposed for unit testing.
  static Map<String, List<ClipItem>> groupByCategory(
    List<ClipItem> items, {
    String fallbackKey = '未分类',
  }) {
    final groups = <String, List<ClipItem>>{};
    for (final item in items) {
      final key = (item.categoryPath?.trim().isNotEmpty ?? false)
          ? item.categoryPath!
          : fallbackKey;
      groups.putIfAbsent(key, () => []).add(item);
    }
    final keys = groups.keys.toList()..sort((a, b) {
      final aFallback = a == fallbackKey;
      final bFallback = b == fallbackKey;
      if (aFallback != bFallback) return aFallback ? 1 : -1;
      return a.toLowerCase().compareTo(b.toLowerCase());
    });
    final ordered = <String, List<ClipItem>>{};
    for (final key in keys) {
      ordered[key] = groups[key]!;
    }
    return ordered;
  }

  @override
  State<SearchPage> createState() => _SearchPageState();
}

class _SearchPageState extends State<SearchPage> {
  final _controller = TextEditingController();

  /// Hybrid mode keeps merged keyword + semantic results; exact-match mode
  /// narrows to verbatim substring hits via [SearchPage.exactMatch].
  bool _hybrid = true;

  ClipStore get store => widget.store;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        leading: IconButton(
          tooltip: '返回',
          icon: const Icon(Icons.arrow_back),
          onPressed: () => context.pop(),
        ),
        title: const Text('全局搜索'),
      ),
      body: AnimatedBuilder(
        animation: store,
        builder: (context, _) {
          final raw = store.filtered;
          final items = _hybrid ? raw : SearchPage.exactMatch(raw, store.query);
          return SafeArea(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: const EdgeInsets.all(AppSpacing.pageMargin),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      _SearchHeader(
                        hybrid: _hybrid,
                        onMode: (value) => setState(() => _hybrid = value),
                      ),
                      const SizedBox(height: AppSpacing.lg),
                      _SearchField(
                        controller: _controller,
                        resultCount: items.length,
                        onChanged: store.setQuery,
                        onClear: () {
                          _controller.clear();
                          store.setQuery('');
                        },
                      ),
                      const SizedBox(height: AppSpacing.md),
                      _SourceFilterRow(store: store),
                    ],
                  ),
                ),
                Expanded(
                  child: store.loading
                      ? const Center(child: CircularProgressIndicator())
                      : items.isEmpty
                          ? const Center(
                              child: Text(
                                '没有找到匹配的剪藏',
                                style: TextStyle(color: AppColors.onSurfaceVariant),
                              ),
                            )
                          : _ResultList(
                              items: items,
                              store: store,
                              query: store.query,
                            ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }
}

/// Title row with the semantic / exact-match segmented toggle (visual only).
class _SearchHeader extends StatelessWidget {
  const _SearchHeader({required this.hybrid, required this.onMode});

  final bool hybrid;
  final ValueChanged<bool> onMode;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Expanded(child: Text('全局搜索与智能分类', style: AppTextStyles.headlineLg)),
        Container(
          padding: const EdgeInsets.all(AppSpacing.xs),
          decoration: BoxDecoration(
            color: AppColors.surfaceContainer,
            borderRadius: BorderRadius.circular(AppRadius.md),
            border: Border.all(color: AppColors.outlineVariant),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              _ModeButton(
                label: '混合检索（语义 + 关键词）',
                active: hybrid,
                onTap: () => onMode(true),
              ),
              _ModeButton(
                label: '仅全文精确匹配',
                active: !hybrid,
                onTap: () => onMode(false),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _ModeButton extends StatelessWidget {
  const _ModeButton({
    required this.label,
    required this.active,
    required this.onTap,
  });

  final String label;
  final bool active;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: active ? AppColors.surfaceLowest : Colors.transparent,
      borderRadius: BorderRadius.circular(AppRadius.sm),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(AppRadius.sm),
        child: Padding(
          padding: const EdgeInsets.symmetric(
            horizontal: AppSpacing.md,
            vertical: AppSpacing.xs + 2,
          ),
          child: Text(
            label,
            style: AppTextStyles.labelMd.copyWith(
              color: active ? AppColors.primary : AppColors.onSurfaceVariant,
            ),
          ),
        ),
      ),
    );
  }
}

/// Large hero search input: leading search icon, live result count in mono.
class _SearchField extends StatelessWidget {
  const _SearchField({
    required this.controller,
    required this.resultCount,
    required this.onChanged,
    required this.onClear,
  });

  final TextEditingController controller;
  final int resultCount;
  final ValueChanged<String> onChanged;
  final VoidCallback onClear;

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        color: AppColors.surfaceLowest,
        borderRadius: BorderRadius.circular(AppRadius.md),
        border: Border.all(color: AppColors.primary),
      ),
      child: Row(
        children: [
          const Padding(
            padding: EdgeInsets.only(left: AppSpacing.md),
            child: Icon(Icons.search, size: 20, color: AppColors.primary),
          ),
          Expanded(
            child: TextField(
              controller: controller,
              autofocus: true,
              onChanged: onChanged,
              decoration: const InputDecoration(
                hintText: '搜索正文、原网址、AI 概要或 #标签...',
                border: InputBorder.none,
                contentPadding: EdgeInsets.symmetric(
                  horizontal: AppSpacing.md,
                  vertical: AppSpacing.md,
                ),
                isDense: true,
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.only(right: AppSpacing.sm),
            child: Text(
              '$resultCount 条结果',
              style: AppTextStyles.monoSm.copyWith(
                color: AppColors.onSurfaceVariant,
              ),
            ),
          ),
          ValueListenableBuilder<TextEditingValue>(
            valueListenable: controller,
            builder: (context, value, _) => value.text.isEmpty
                ? const SizedBox.shrink()
                : IconButton(
                    tooltip: '清除搜索',
                    icon: const Icon(Icons.clear, size: 18),
                    onPressed: onClear,
                  ),
          ),
        ],
      ),
    );
  }
}

/// Source-platform filter pills: "全部" plus every source with a clip count.
class _SourceFilterRow extends StatelessWidget {
  const _SourceFilterRow({required this.store});

  final ClipStore store;

  @override
  Widget build(BuildContext context) {
    final sources = store.sourceCounts.keys.toList();
    return Wrap(
      spacing: AppSpacing.sm,
      runSpacing: AppSpacing.sm,
      children: [
        FilterPill(
          label: '全部',
          active: store.activeSource == null,
          onTap: () => store.setSourceFilter(null),
        ),
        for (final source in sources)
          FilterPill(
            label: source,
            active: store.activeSource == source,
            onTap: () => store.setSourceFilter(source),
          ),
      ],
    );
  }
}

class _ResultList extends StatelessWidget {
  const _ResultList({
    required this.items,
    required this.store,
    required this.query,
  });

  final List<ClipItem> items;
  final ClipStore store;
  final String query;

  @override
  Widget build(BuildContext context) {
    final groups = SearchPage.groupByCategory(items);
    final entries = groups.entries.toList();
    final rows = <_ResultRow>[];
    for (final entry in entries) {
      rows.add(_ResultRow.header(entry.key, entry.value.length));
      for (final item in entry.value) {
        rows.add(_ResultRow.card(item));
      }
    }
    return ListView.builder(
      padding: const EdgeInsets.fromLTRB(
        AppSpacing.pageMargin,
        0,
        AppSpacing.pageMargin,
        AppSpacing.pageMargin,
      ),
      itemCount: rows.length,
      itemBuilder: (context, index) {
        final row = rows[index];
        final item = row.item;
        if (item == null) {
          return Padding(
            padding: const EdgeInsets.only(bottom: AppSpacing.sm),
            child: Row(
              children: [
                const Icon(
                  Icons.auto_awesome_outlined,
                  size: 18,
                  color: AppColors.tertiary,
                ),
                const SizedBox(width: AppSpacing.sm),
                Text(row.title!, style: AppTextStyles.titleSm),
                const SizedBox(width: AppSpacing.sm),
                Text(
                  '${row.count}',
                  style: AppTextStyles.monoSm.copyWith(
                    color: AppColors.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          );
        }
        return Padding(
          padding: const EdgeInsets.only(bottom: AppSpacing.md),
          child: _ResultCard(
            item: item,
            score: store.semanticScore[item.id],
            query: query,
            onTap: () => context.push('/item/${item.id}'),
          ),
        );
      },
    );
  }
}

/// Flattened row for [_ResultList]: either a category group header or a clip
/// card, so the list can build lazily through [ListView.builder].
class _ResultRow {
  _ResultRow.header(this.title, this.count) : item = null;
  _ResultRow.card(this.item) : title = null, count = 0;

  final String? title;
  final int count;
  final ClipItem? item;
}

class _ResultCard extends StatelessWidget {
  const _ResultCard({
    required this.item,
    required this.score,
    required this.query,
    required this.onTap,
  });

  final ClipItem item;
  final double? score;
  final String query;
  final VoidCallback onTap;

  String get _metaText {
    final time = formatClipTime(item.clippedAt);
    if (score == null) return time;
    return '匹配度 ${(score! * 100).round()}% · $time';
  }

  @override
  Widget build(BuildContext context) {
    final excerpt = item.excerpt?.trim() ?? '';
    final tags = item.tagIds;
    final url = item.url.trim();
    return AppCard(
      onTap: onTap,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SourceBadge(label: sourceLabelOf(item)),
              const SizedBox(width: AppSpacing.sm),
              Expanded(
                child: Text(
                  item.title,
                  style: AppTextStyles.titleMd,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              const SizedBox(width: AppSpacing.sm),
              Text(
                _metaText,
                style: AppTextStyles.monoSm.copyWith(
                  color: AppColors.onSurfaceVariant,
                ),
              ),
            ],
          ),
          if (excerpt.isNotEmpty) ...[
            const SizedBox(height: AppSpacing.sm),
            _HighlightedExcerpt(text: excerpt, query: query),
          ],
          if (tags.isNotEmpty || url.isNotEmpty) ...[
            const SizedBox(height: AppSpacing.sm),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Wrap(
                    spacing: AppSpacing.sm,
                    runSpacing: AppSpacing.xs,
                    children: [for (final tag in tags) TagChip(label: tag)],
                  ),
                ),
                if (url.isNotEmpty) ...[
                  const SizedBox(width: AppSpacing.md),
                  Flexible(
                    child: Text(
                      url,
                      style: AppTextStyles.monoSm.copyWith(
                        color: AppColors.primary,
                      ),
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ],
              ],
            ),
          ],
        ],
      ),
    );
  }
}

/// Excerpt paragraph that wraps query matches in the warning-container
/// highlight used by the Stitch search result cards.
class _HighlightedExcerpt extends StatelessWidget {
  const _HighlightedExcerpt({required this.text, required this.query});

  final String text;
  final String query;

  List<TextSpan> _buildSpans() {
    final q = query.trim();
    if (q.isEmpty) return [TextSpan(text: text)];
    final lower = text.toLowerCase();
    final needle = q.toLowerCase();
    final spans = <TextSpan>[];
    var start = 0;
    var idx = lower.indexOf(needle);
    while (idx >= 0) {
      if (idx > start) spans.add(TextSpan(text: text.substring(start, idx)));
      spans.add(
        TextSpan(
          text: text.substring(idx, idx + q.length),
          style: TextStyle(
            color: AppColors.onWarningContainer,
            background: Paint()..color = AppColors.warningContainer,
          ),
        ),
      );
      start = idx + q.length;
      idx = lower.indexOf(needle, start);
    }
    if (start < text.length) {
      spans.add(TextSpan(text: text.substring(start)));
    }
    return spans;
  }

  @override
  Widget build(BuildContext context) {
    return Text.rich(
      TextSpan(
        children: _buildSpans(),
        style: AppTextStyles.bodyMd.copyWith(color: AppColors.onSurfaceVariant),
      ),
      maxLines: 3,
      overflow: TextOverflow.ellipsis,
    );
  }
}
