import 'package:material_ui/material_ui.dart';
import 'package:go_router/go_router.dart';
import '../../data/models/clip_item.dart';
import '../../state/clip_store.dart';

/// Independent global search screen: hybrid keyword + semantic results,
/// grouped by AI category, with an AI-summary preview per result card and a
/// source-platform filter row.
class SearchPage extends StatefulWidget {
  const SearchPage({super.key, required this.store});

  final ClipStore store;

  /// Groups active items by their AI category path; uncategorized items go
  /// to [fallbackKey]. Exposed for unit testing.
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
    return groups;
  }

  @override
  State<SearchPage> createState() => _SearchPageState();
}

class _SearchPageState extends State<SearchPage> {
  final _controller = TextEditingController();

  ClipStore get store => widget.store;

  @override
  void initState() {
    super.initState();
    // The search screen owns its own filter context; start clean each open.
    store.clearFilters();
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: TextField(
          controller: _controller,
          autofocus: true,
          decoration: InputDecoration(
            hintText: '搜索正文、原网址、AI 概要或 #标签...',
            prefixIcon: const Icon(Icons.search),
            border: InputBorder.none,
            suffixIcon: ValueListenableBuilder<TextEditingValue>(
              valueListenable: _controller,
              builder: (context, value, _) => value.text.isEmpty
                  ? const SizedBox.shrink()
                  : IconButton(
                      tooltip: '清除搜索',
                      icon: const Icon(Icons.clear),
                      onPressed: () {
                        _controller.clear();
                        store.setQuery('');
                      },
                    ),
            ),
          ),
          onChanged: store.setQuery,
        ),
      ),
      body: AnimatedBuilder(
        animation: store,
        builder: (context, _) {
          final items = store.filtered;
          return Column(
            children: [
              _SourceFilterRow(store: store),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: Text(
                    store.query.trim().isEmpty
                        ? '共 ${items.length} 条剪藏'
                        : '${items.length} 条结果',
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ),
              ),
              Expanded(
                child: store.loading
                    ? const Center(child: CircularProgressIndicator())
                    : items.isEmpty
                        ? const Center(
                            child: Text(
                              '没有找到匹配的剪藏',
                              style: TextStyle(color: Colors.grey),
                            ),
                          )
                        : _ResultList(items: items, store: store),
              ),
            ],
          );
        },
      ),
    );
  }
}

/// Source-platform filter chips: "全部" plus every source with a count.
class _SourceFilterRow extends StatelessWidget {
  const _SourceFilterRow({required this.store});

  final ClipStore store;

  @override
  Widget build(BuildContext context) {
    final sources = store.sourceCounts.keys.toList();
    return SizedBox(
      height: 44,
      child: ListView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 16),
        children: [
          Padding(
            padding: const EdgeInsets.only(right: 8),
            child: FilterChip(
              label: const Text('全部'),
              selected: store.activeSource == null,
              onSelected: (_) => store.setSourceFilter(null),
            ),
          ),
          for (final source in sources)
            Padding(
              padding: const EdgeInsets.only(right: 8),
              child: FilterChip(
                label: Text(source),
                selected: store.activeSource == source,
                onSelected: (_) => store.setSourceFilter(source),
              ),
            ),
        ],
      ),
    );
  }
}

class _ResultList extends StatelessWidget {
  const _ResultList({required this.items, required this.store});

  final List<ClipItem> items;
  final ClipStore store;

  @override
  Widget build(BuildContext context) {
    final groups = SearchPage.groupByCategory(items);
    final entries = groups.entries.toList();
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        for (final entry in entries) ...[
          Padding(
            padding: const EdgeInsets.fromLTRB(0, 8, 0, 8),
            child: Row(
              children: [
                const Icon(Icons.auto_awesome_outlined, size: 18),
                const SizedBox(width: 8),
                Text(
                  entry.key,
                  style: Theme.of(context).textTheme.titleSmall,
                ),
                const SizedBox(width: 8),
                Text(
                  '${entry.value.length}',
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ],
            ),
          ),
          for (final item in entry.value)
            _ResultCard(
              item: item,
              score: store.semanticScore[item.id],
              onTap: () => context.push('/item/${item.id}'),
            ),
        ],
      ],
    );
  }
}

class _ResultCard extends StatelessWidget {
  const _ResultCard({
    required this.item,
    required this.score,
    required this.onTap,
  });

  final ClipItem item;
  final double? score;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final excerpt = item.excerpt?.trim() ?? '';
    return Card(
      margin: const EdgeInsets.only(bottom: 12),
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      item.title,
                      style: theme.textTheme.titleMedium,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  if (score != null)
                    Padding(
                      padding: const EdgeInsets.only(left: 8),
                      child: Chip(
                        padding: EdgeInsets.zero,
                        label: Text('匹配度 ${(score! * 100).round()}%'),
                      ),
                    ),
                ],
              ),
              if (excerpt.isNotEmpty) ...[
                const SizedBox(height: 8),
                Text(
                  excerpt,
                  style: theme.textTheme.bodyMedium,
                  maxLines: 3,
                  overflow: TextOverflow.ellipsis,
                ),
              ],
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Icon(
                    Icons.public_outlined,
                    size: 14,
                    color: theme.colorScheme.outline,
                  ),
                  Text(
                    ClipStore.sourceLabel(item),
                    style: theme.textTheme.bodySmall,
                  ),
                  Text(
                    '· ${item.clippedAt.toLocal().toString().substring(0, 10)}',
                    style: theme.textTheme.bodySmall,
                  ),
                  if (item.categoryPath != null &&
                      item.categoryPath!.isNotEmpty)
                    Text(
                      '· 分类：${item.categoryPath}',
                      style: theme.textTheme.bodySmall,
                    ),
                ],
              ),
              if (item.tagIds.isNotEmpty) ...[
                const SizedBox(height: 8),
                Wrap(
                  spacing: 6,
                  children: item.tagIds
                      .map((t) => Chip(label: Text(t), padding: EdgeInsets.zero))
                      .toList(),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
