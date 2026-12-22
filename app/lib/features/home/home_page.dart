import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';
import '../../core/utils/share_text.dart';
import '../../data/models/clip_item.dart';
import '../../state/clip_store.dart';
import '../detail/item_detail_page.dart';

/// Width threshold (logical pixels) above which the library renders as a
/// three-pane desktop workspace: sidebar · list · reading detail. Below it
/// the list takes the whole screen and detail opens as a pushed route.
const double _kWideLayoutWidth = 1024;

class HomePage extends StatefulWidget {
  const HomePage({super.key, required this.store});

  final ClipStore store;

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  String? _selectedId;

  @override
  void initState() {
    super.initState();
    widget.store.load();
  }

  @override
  Widget build(BuildContext context) {
    final store = widget.store;
    return Scaffold(
      appBar: AppBar(
        title: const Text('PickClip · 拾集'),
        actions: [
          IconButton(
            tooltip: '全局搜索 (Ctrl+K)',
            onPressed: () => context.push('/search'),
            icon: const Icon(Icons.search),
          ),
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
      body: CallbackShortcuts(
        bindings: {
          const SingleActivator(LogicalKeyboardKey.keyK, control: true):
              () => context.push('/search'),
        },
        child: LayoutBuilder(
        builder: (context, constraints) {
          final wide = constraints.maxWidth >= _kWideLayoutWidth;
          if (!wide) {
            return _LibraryPane(
              store: store,
              selectedId: _selectedId,
              onSelect: (item) => context.push('/item/${item.id}'),
            );
          }
          return Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _HomeSidebar(
                store: store,
                onOpenSettings: () => context.push('/settings'),
              ),
              Expanded(
                flex: 5,
                child: _LibraryPane(
                  store: store,
                  selectedId: _selectedId,
                  onSelect: (item) => setState(() => _selectedId = item.id),
                ),
              ),
              Expanded(
                flex: 6,
                child: _DetailPane(
                  store: store,
                  selectedId: _selectedId,
                ),
              ),
            ],
          );
        },
        ),
      ),
      floatingActionButton: FloatingActionButton(
        onPressed: () => context.push('/capture'),
        child: const Icon(Icons.add_link),
      ),
    );
  }
}

/// Left navigation / source-filter sidebar for the wide desktop layout.
class _HomeSidebar extends StatelessWidget {
  const _HomeSidebar({required this.store, required this.onOpenSettings});

  final ClipStore store;
  final VoidCallback onOpenSettings;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final sourceCounts = store.sourceCounts;
    return Container(
      width: 240,
      decoration: BoxDecoration(
        border: Border(
          right: BorderSide(color: theme.dividerColor),
        ),
      ),
      child: AnimatedBuilder(
        animation: store,
        builder: (context, _) {
          final total = store.items.where((e) => !e.isDeleted).length;
          return ListView(
            padding: const EdgeInsets.symmetric(vertical: 8),
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
                child: Text('个人知识库', style: theme.textTheme.titleMedium),
              ),
              _SidebarTile(
                icon: Icons.inbox_outlined,
                label: '全部剪藏',
                count: total,
                selected: store.activeSource == null,
                onTap: store.clearFilters,
              ),
              const SizedBox(height: 8),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
                child: Text('来源平台', style: theme.textTheme.titleSmall),
              ),
              for (final entry in sourceCounts.entries)
                _SidebarTile(
                  icon: Icons.public_outlined,
                  label: entry.key,
                  count: entry.value,
                  selected: store.activeSource == entry.key,
                  onTap: () => store.setSourceFilter(entry.key),
                ),
              const SizedBox(height: 12),
              const Divider(height: 1),
              _SidebarTile(
                icon: Icons.sync_alt_outlined,
                label: '同步与导入导出',
                selected: false,
                onTap: onOpenSettings,
              ),
            ],
          );
        },
      ),
    );
  }
}

class _SidebarTile extends StatelessWidget {
  const _SidebarTile({
    required this.icon,
    required this.label,
    required this.selected,
    required this.onTap,
    this.count,
  });

  final IconData icon;
  final String label;
  final bool selected;
  final VoidCallback onTap;
  final int? count;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final color = selected ? theme.colorScheme.primary : null;
    return ListTile(
      dense: true,
      leading: Icon(icon, color: color),
      title: Text(label, style: TextStyle(color: color)),
      trailing: count == null
          ? null
          : Text(
              '$count',
              style: theme.textTheme.bodySmall?.copyWith(color: color),
            ),
      selected: selected,
      onTap: onTap,
    );
  }
}

/// Middle column: search box, active filter chips and the item list.
class _LibraryPane extends StatefulWidget {
  const _LibraryPane({
    required this.store,
    required this.selectedId,
    required this.onSelect,
  });

  final ClipStore store;
  final String? selectedId;
  final ValueChanged<ClipItem> onSelect;

  @override
  State<_LibraryPane> createState() => _LibraryPaneState();
}

class _LibraryPaneState extends State<_LibraryPane> {
  final _searchController = TextEditingController();

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final store = widget.store;
    return Column(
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
          builder: (context, _) => _FilterChips(store: store),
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
                    selected: items[i].id == widget.selectedId,
                    onTap: () => widget.onSelect(items[i]),
                  ),
                  separatorBuilder: (_, _) => const Divider(height: 1),
                ),
              );
            },
          ),
        ),
      ],
    );
  }
}

/// Active tag / collection / source filter chips with per-filter clear.
class _FilterChips extends StatelessWidget {
  const _FilterChips({required this.store});

  final ClipStore store;

  @override
  Widget build(BuildContext context) {
    final chips = <Widget>[];
    final tag = store.activeTag;
    if (tag != null) {
      chips.add(_FilterChip(
        label: tag,
        onClear: () => store.setTagFilter(null),
      ));
    }
    final collection = store.activeCollection;
    if (collection != null) {
      chips.add(_FilterChip(
        label: collection,
        onClear: () => store.setCollectionFilter(null),
      ));
    }
    final source = store.activeSource;
    if (source != null) {
      chips.add(_FilterChip(
        label: source,
        onClear: () => store.setSourceFilter(null),
      ));
    }
    if (chips.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 0, 12, 4),
      child: Wrap(
        spacing: 8,
        children: [
          ...chips,
          ActionChip(
            avatar: const Icon(Icons.filter_alt_off_outlined, size: 18),
            label: const Text('清除全部'),
            onPressed: store.clearFilters,
          ),
        ],
      ),
    );
  }
}

class _FilterChip extends StatelessWidget {
  const _FilterChip({required this.label, required this.onClear});

  final String label;
  final VoidCallback onClear;

  @override
  Widget build(BuildContext context) {
    return ActionChip(
      avatar: const Icon(Icons.filter_alt_outlined, size: 18),
      label: Text(label),
      onPressed: onClear,
    );
  }
}

/// Right reading pane shown only in the wide layout.
class _DetailPane extends StatelessWidget {
  const _DetailPane({required this.store, required this.selectedId});

  final ClipStore store;
  final String? selectedId;

  @override
  Widget build(BuildContext context) {
    if (selectedId == null) {
      return const Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.menu_open_outlined, size: 40, color: Colors.grey),
            SizedBox(height: 12),
            Text('选择一条剪藏查看详情', style: TextStyle(color: Colors.grey)),
          ],
        ),
      );
    }
    return ItemDetailPage(store: store, itemId: selectedId!);
  }
}

class _ClipTile extends StatelessWidget {
  const _ClipTile({
    required this.item,
    required this.onTap,
    required this.selected,
  });

  final ClipItem item;
  final VoidCallback onTap;
  final bool selected;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return ListTile(
      selected: selected,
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
