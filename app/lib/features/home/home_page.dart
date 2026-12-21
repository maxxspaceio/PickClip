import 'package:material_ui/material_ui.dart';
import 'package:go_router/go_router.dart';
import '../../core/utils/share_text.dart';
import '../../data/models/clip_item.dart';
import '../../state/clip_store.dart';

class HomePage extends StatefulWidget {
  const HomePage({super.key, required this.store});

  final ClipStore store;

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  final _searchController = TextEditingController();

  @override
  void initState() {
    super.initState();
    widget.store.load();
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final store = widget.store;
    return Scaffold(
      appBar: AppBar(
        title: const Text('PickClip · 拾集'),
        actions: [
          IconButton(
            tooltip: '标签',
            onPressed: () => context.push('/tags'),
            icon: const Icon(Icons.label_outline),
          ),
          IconButton(
            tooltip: '集合',
            onPressed: () => context.push('/collections'),
            icon: const Icon(Icons.folder_outlined),
          ),
          IconButton(
            tooltip: '设置',
            onPressed: () => context.push('/settings'),
            icon: const Icon(Icons.settings_outlined),
          ),
        ],
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.all(12),
            child: TextField(
              controller: _searchController,
              decoration: InputDecoration(
                hintText: '搜索标题、摘要、正文、标签...',
                prefixIcon: const Icon(Icons.search),
                border: const OutlineInputBorder(),
                suffixIcon: ValueListenableBuilder<TextEditingValue>(
                  valueListenable: _searchController,
                  builder: (context, value, _) => value.text.isEmpty
                      ? const SizedBox.shrink()
                      : IconButton(
                          tooltip: '清除搜索',
                          icon: const Icon(Icons.clear),
                          onPressed: () {
                            _searchController.clear();
                            store.setQuery('');
                          },
                        ),
                ),
              ),
              onChanged: store.setQuery,
            ),
          ),
          AnimatedBuilder(
            animation: store,
            builder: (context, _) {
              final label = store.activeTag ?? store.activeCollection;
              if (label == null) return const SizedBox.shrink();
              return Padding(
                padding: const EdgeInsets.fromLTRB(12, 0, 12, 4),
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: ActionChip(
                    avatar: const Icon(Icons.filter_alt_outlined, size: 18),
                    label: Text(label),
                    onPressed: store.clearFilters,
                  ),
                ),
              );
            },
          ),
          Expanded(
            child: AnimatedBuilder(
              animation: store,
              builder: (context, _) {
                final items = store.filtered;
                if (store.loading) {
                  return const Center(child: CircularProgressIndicator());
                }
                if (items.isEmpty) {
                  final query = store.query.trim();
                  return Center(
                    child: Text(
                      ShareText.emptyStateMessage(
                        hasQuery: query.isNotEmpty,
                        query: query,
                      ),
                    ),
                  );
                }
                return RefreshIndicator(
                  onRefresh: store.load,
                  child: ListView.separated(
                    itemCount: items.length,
                    itemBuilder: (context, i) => _ClipTile(
                      item: items[i],
                      onTap: () => context.push('/item/${items[i].id}'),
                    ),
                    separatorBuilder: (_, _) => const Divider(height: 1),
                  ),
                );
              },
            ),
          ),
        ],
      ),
      floatingActionButton: FloatingActionButton(
        onPressed: () => context.push('/capture'),
        child: const Icon(Icons.add_link),
      ),
    );
  }
}

class _ClipTile extends StatelessWidget {
  const _ClipTile({required this.item, required this.onTap});

  final ClipItem item;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return ListTile(
      onTap: onTap,
      title: Text(item.title, maxLines: 1, overflow: TextOverflow.ellipsis),
      subtitle: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (item.excerpt != null && item.excerpt!.isNotEmpty)
            Text(
              item.excerpt!,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.bodySmall,
            ),
          if (item.tagIds.isNotEmpty)
            Wrap(
              spacing: 6,
              children: item.tagIds
                  .map((t) => Chip(label: Text(t), padding: EdgeInsets.zero))
                  .toList(),
            ),
        ],
      ),
      trailing: const Icon(Icons.chevron_right),
    );
  }
}
