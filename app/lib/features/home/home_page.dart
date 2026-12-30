import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';

import '../../app/ui/pick_components.dart';
import '../../core/utils/clip_format.dart';
import '../../core/utils/share_text.dart';
import '../../data/models/clip_item.dart';
import '../../state/clip_store.dart';
import '../detail/item_detail_page.dart';
import '../quick_panel/quick_panel.dart';

/// Width threshold (logical pixels) above which the library renders as a
/// three-pane desktop workspace: rail · list · reading detail. Below it the
/// list takes the whole screen and detail opens as a pushed route.
const double _kWideLayoutWidth = 1024;

/// Remaining scroll distance below which the next page is disclosed.
const double _loadMoreThreshold = 240;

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
      drawer: _HomeDrawer(store: store),
      body: CallbackShortcuts(
        bindings: {
          const SingleActivator(LogicalKeyboardKey.keyK, control: true): () =>
              context.push('/search'),
        },
        child: Column(
          children: [
            _TitleBar(
              store: store,
              onSearch: () => context.push('/search'),
              onNewClip: () => context.push('/capture'),
              onQuickCapture: () => QuickPanel.show(
                context,
                store,
                onOpenItem: (id) => context.push('/item/$id'),
              ),
            ),
            Expanded(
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
                      _HomeRail(store: store),
                      Expanded(
                        flex: 5,
                        child: _LibraryPane(
                          store: store,
                          selectedId: _selectedId,
                          onSelect: (item) =>
                              setState(() => _selectedId = item.id),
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
          ],
        ),
      ),
      bottomNavigationBar:
          MediaQuery.sizeOf(context).width < _kWideLayoutWidth
          ? _HomeBottomNav(
              onHome: () => context.go('/'),
              onSearch: () => context.push('/search'),
              onNewClip: () => context.push('/capture'),
              onOpenDrawer: () => Scaffold.of(context).openDrawer(),
            )
          : null,
    );
  }
}

/// Primary destinations for the narrow-screen bottom navigation bar.
class _HomeBottomNav extends StatelessWidget {
  const _HomeBottomNav({
    required this.onHome,
    required this.onSearch,
    required this.onNewClip,
    required this.onOpenDrawer,
  });

  final VoidCallback onHome;
  final VoidCallback onSearch;
  final VoidCallback onNewClip;
  final VoidCallback onOpenDrawer;

  @override
  Widget build(BuildContext context) {
    return NavigationBar(
      selectedIndex: 0,
      destinations: [
        const NavigationDestination(
          icon: Icon(Icons.inbox_outlined),
          label: '库',
        ),
        const NavigationDestination(
          icon: Icon(Icons.manage_search_outlined),
          label: '搜索',
        ),
        const NavigationDestination(
          icon: Icon(Icons.add),
          label: '新建',
        ),
        const NavigationDestination(
          icon: Icon(Icons.menu_outlined),
          label: '更多',
        ),
      ],
      onDestinationSelected: (index) {
        switch (index) {
          case 0:
            onHome();
          case 1:
            onSearch();
          case 2:
            onNewClip();
          case 3:
            onOpenDrawer();
        }
      },
    );
  }
}

/// Full destination list for the narrow-screen drawer: tags, collections,
/// sync/export and settings live here alongside the primary bottom-bar
/// entries. Wide-screen users reach the same routes from the rail.
class _HomeDrawer extends StatelessWidget {
  const _HomeDrawer({required this.store});

  final ClipStore store;

  @override
  Widget build(BuildContext context) {
    return Drawer(
      child: ListView(
        padding: EdgeInsets.zero,
        children: [
          const DrawerHeader(
            decoration: BoxDecoration(color: AppColors.surfaceLow),
            child: Text('PickClip · 拾集', style: AppTextStyles.titleMd),
          ),
          ListTile(
            leading: const Icon(Icons.inbox_outlined),
            title: const Text('全部剪藏'),
            onTap: () {
              store.clearFilters();
              context.go('/');
            },
          ),
          ListTile(
            leading: const Icon(Icons.manage_search_outlined),
            title: const Text('全局搜索'),
            onTap: () => context.push('/search'),
          ),
          ListTile(
            leading: const Icon(Icons.label_outline),
            title: const Text('标签'),
            onTap: () => context.push('/tags'),
          ),
          ListTile(
            leading: const Icon(Icons.folder_outlined),
            title: const Text('集合'),
            onTap: () => context.push('/collections'),
          ),
          ListTile(
            leading: const Icon(Icons.sync_alt_outlined),
            title: const Text('同步与导入导出'),
            onTap: () => context.push('/sync-export'),
          ),
          ListTile(
            leading: const Icon(Icons.settings_outlined),
            title: const Text('设置'),
            onTap: () => context.push('/settings'),
          ),
        ],
      ),
    );
  }
}

/// Shared desktop titlebar: brand block, knowledge-base chip, search trigger
/// with Ctrl+K hint, and the primary "新建剪藏" action. Window minimize /
/// maximize / close buttons are provided by the native desktop frame and are
/// intentionally not duplicated here.
class _TitleBar extends StatelessWidget {
  const _TitleBar({
    required this.store,
    required this.onSearch,
    required this.onNewClip,
    required this.onQuickCapture,
  });

  final ClipStore store;
  final VoidCallback onSearch;
  final VoidCallback onNewClip;
  final VoidCallback onQuickCapture;

  @override
  Widget build(BuildContext context) {
    final compact = MediaQuery.sizeOf(context).width < _kWideLayoutWidth;
    return Container(
      height: 48,
      padding: const EdgeInsets.symmetric(horizontal: AppSpacing.md),
      decoration: const BoxDecoration(
        color: AppColors.surfaceLow,
        border: Border(bottom: BorderSide(color: AppColors.outlineVariant)),
      ),
      child: Row(
        children: [
          Container(
            width: 28,
            height: 28,
            decoration: BoxDecoration(
              color: AppColors.primary,
              borderRadius: BorderRadius.circular(AppRadius.sm),
            ),
            child: const Icon(
              Icons.bookmarks,
              size: 18,
              color: AppColors.onPrimary,
            ),
          ),
          const SizedBox(width: AppSpacing.sm),
          Text('PickClip · 拾集', style: AppTextStyles.titleMd),
          if (!compact) ...[
            const SizedBox(width: AppSpacing.md),
            Container(
              padding: const EdgeInsets.symmetric(
                horizontal: AppSpacing.sm,
                vertical: AppSpacing.xs,
              ),
              decoration: BoxDecoration(
                color: AppColors.surfaceLowest,
                borderRadius: BorderRadius.circular(AppRadius.md),
                border: Border.all(color: AppColors.outlineVariant),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(
                    Icons.folder_open,
                    size: 14,
                    color: AppColors.onSurfaceVariant,
                  ),
                  const SizedBox(width: AppSpacing.xs),
                  Text('个人知识库', style: AppTextStyles.labelMd),
                ],
              ),
            ),
          ],
          const SizedBox(width: AppSpacing.sm),
          _SyncStatusBadge(store: store),
          const SizedBox(width: AppSpacing.md),
          Expanded(
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 448),
                child: _SearchTrigger(onTap: onSearch),
              ),
            ),
          ),
          const SizedBox(width: AppSpacing.md),
          if (!compact)
            AppIconButton(
              icon: Icons.bolt_outlined,
              tooltip: '快捷剪藏',
              onPressed: onQuickCapture,
            )
          else
            PopupMenuButton<String>(
              tooltip: '更多操作',
              onSelected: (_) => onQuickCapture(),
              itemBuilder: (context) => const [
                PopupMenuItem(
                  value: 'quick',
                  child: Row(
                    children: [
                      Icon(Icons.bolt_outlined, size: 18),
                      SizedBox(width: AppSpacing.sm),
                      Text('快捷剪藏'),
                    ],
                  ),
                ),
              ],
            ),
          const SizedBox(width: AppSpacing.sm),
          AppPrimaryButton(
            label: '新建剪藏',
            icon: Icons.add,
            onPressed: onNewClip,
          ),
        ],
      ),
    );
  }
}

class _SearchTrigger extends StatelessWidget {
  const _SearchTrigger({required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: AppColors.surfaceLowest,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppRadius.md),
        side: const BorderSide(color: AppColors.outlineVariant),
      ),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(AppRadius.md),
        child: const Padding(
          padding: EdgeInsets.symmetric(
            horizontal: AppSpacing.md,
            vertical: AppSpacing.sm,
          ),
          child: Row(
            children: [
              Icon(Icons.search, size: 18, color: AppColors.onSurfaceVariant),
              SizedBox(width: AppSpacing.sm),
              Expanded(
                child: Text(
                  '搜索正文、原网址、AI 概要或 #标签...',
                  style: AppTextStyles.bodySm,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              SizedBox(width: AppSpacing.sm),
              _KbdHint('Ctrl+K'),
            ],
          ),
        ),
      ),
    );
  }
}

class _KbdHint extends StatelessWidget {
  const _KbdHint(this.label);

  final String label;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(
        horizontal: AppSpacing.sm,
        vertical: 2,
      ),
      decoration: BoxDecoration(
        color: AppColors.surfaceContainer,
        borderRadius: BorderRadius.circular(AppRadius.sm),
      ),
      child: Text(
        label,
        style: AppTextStyles.monoSm.copyWith(color: AppColors.onSurfaceVariant),
      ),
    );
  }
}

/// Left navigation rail: main entries, AI categories, source platforms and a
/// local-storage footer. Counts come from the live store; category/source
/// rows reuse the same rail item styling as the main navigation.
class _HomeRail extends StatelessWidget {
  const _HomeRail({required this.store});

  final ClipStore store;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 240,
      decoration: const BoxDecoration(
        color: AppColors.surfaceLow,
        border: Border(right: BorderSide(color: AppColors.outlineVariant)),
      ),
      child: AnimatedBuilder(
        animation: store,
        builder: (context, _) {
          final total = store.items.where((e) => !e.isDeleted).length;
          final categories = store.categoryPaths;
          final sources = store.sourceCounts.entries.toList();
          final filtersClear =
              store.activeTag == null &&
              store.activeCollection == null &&
              store.activeCategory == null &&
              store.activeSource == null;
          return ListView(
            padding: const EdgeInsets.all(AppSpacing.md),
            children: [
              RailNavItem(
                icon: Icons.inbox_outlined,
                label: '全部剪藏',
                count: '$total',
                active: filtersClear,
                onTap: store.clearFilters,
              ),
              const SizedBox(height: AppSpacing.xs),
              RailNavItem(
                icon: Icons.manage_search_outlined,
                label: '全局搜索',
                onTap: () => context.push('/search'),
              ),
              const SizedBox(height: AppSpacing.xs),
              RailNavItem(
                icon: Icons.label_outlined,
                label: '标签',
                onTap: () => context.push('/tags'),
              ),
              const SizedBox(height: AppSpacing.xs),
              RailNavItem(
                icon: Icons.folder_outlined,
                label: '集合',
                onTap: () => context.push('/collections'),
              ),
              const SizedBox(height: AppSpacing.xs),
              RailNavItem(
                icon: Icons.sync_alt_outlined,
                label: '同步与导入导出',
                onTap: () => context.push('/sync-export'),
              ),
              const SizedBox(height: AppSpacing.xs),
              RailNavItem(
                icon: Icons.settings_outlined,
                label: '设置',
                onTap: () => context.push('/settings'),
              ),
              const SizedBox(height: AppSpacing.lg),
              RailSectionHeader(
                label: 'AI 智能分类',
                trailing: const Icon(
                  Icons.auto_awesome,
                  size: 14,
                  color: AppColors.tertiary,
                ),
              ),
              for (final path in categories)
                _RailRow(
                  label: path,
                  icon: Icons.category_outlined,
                  active: store.activeCategory == path,
                  onTap: () => store.setCategoryFilter(path),
                ),
              const SizedBox(height: AppSpacing.sm),
              const RailSectionHeader(label: '主流平台来源'),
              for (final entry in sources)
                _RailRow(
                  label: entry.key,
                  count: '${entry.value}',
                  icon: Icons.public_outlined,
                  active: store.activeSource == entry.key,
                  onTap: () => store.setSourceFilter(entry.key),
                ),
              const SizedBox(height: AppSpacing.lg),
              const Divider(height: 1),
              const SizedBox(height: AppSpacing.sm),
              Text(
                '本地优先存储',
                style: AppTextStyles.bodySm.copyWith(
                  color: AppColors.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: AppSpacing.xs),
              Text(
                'PickClip Vault',
                style: AppTextStyles.monoSm.copyWith(
                  color: AppColors.onSurfaceVariant,
                ),
                overflow: TextOverflow.ellipsis,
              ),
            ],
          );
        },
      ),
    );
  }
}

class _RailRow extends StatelessWidget {
  const _RailRow({
    required this.label,
    required this.icon,
    this.count,
    this.active = false,
    this.onTap,
  });

  final String label;
  final IconData icon;
  final String? count;
  final bool active;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: RailNavItem(
        icon: icon,
        label: label,
        count: count,
        active: active,
        onTap: onTap,
      ),
    );
  }
}

/// Middle column: search field, active filter chips and the item card list.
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
  final _scrollController = ScrollController();

  @override
  void initState() {
    super.initState();
    _scrollController.addListener(_onScroll);
  }

  void _onScroll() {
    if (!_scrollController.hasClients) return;
    final position = _scrollController.position;
    if (position.pixels >= position.maxScrollExtent - _loadMoreThreshold &&
        widget.store.hasMore) {
      widget.store.showMore();
    }
  }

  @override
  void dispose() {
    _scrollController.removeListener(_onScroll);
    _scrollController.dispose();
    _searchController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final store = widget.store;
    return Column(
      children: [
        _ListHeader(store: store),
        Padding(
          padding: const EdgeInsets.fromLTRB(
            AppSpacing.md,
            AppSpacing.sm,
            AppSpacing.md,
            AppSpacing.sm,
          ),
          child: TextField(
            controller: _searchController,
            decoration: InputDecoration(
              hintText: '在当前库内筛选标题、摘要、标签...',
              prefixIcon: const Icon(Icons.search),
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
              final items = store.pagedItems;
              if (store.loading) {
                return const Center(child: CircularProgressIndicator());
              }
              if (items.isEmpty) {
                final query = store.query.trim();
                final hasFilter = store.hasActiveFilter;
                return Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        ShareText.emptyStateMessage(
                          hasQuery: query.isNotEmpty,
                          hasFilter: hasFilter,
                          query: query,
                        ),
                      ),
                      if (query.isEmpty && !hasFilter) ...[
                        const SizedBox(height: AppSpacing.md),
                        AppPrimaryButton(
                          label: '剪藏第一篇',
                          icon: Icons.add,
                          onPressed: () => context.push('/capture'),
                        ),
                      ],
                    ],
                  ),
                );
              }
              return RefreshIndicator(
                onRefresh: store.load,
                child: ListView.separated(
                  controller: _scrollController,
                  padding: const EdgeInsets.all(AppSpacing.md),
                  itemCount: items.length,
                  separatorBuilder: (_, _) =>
                      const SizedBox(height: AppSpacing.sm),
                  itemBuilder: (context, i) => _ClipCard(
                    key: ValueKey(items[i].id),
                    item: items[i],
                    selected: items[i].id == widget.selectedId,
                    onTap: () => widget.onSelect(items[i]),
                  ),
                ),
              );
            },
          ),
        ),
      ],
    );
  }
}

class _ListHeader extends StatelessWidget {
  const _ListHeader({required this.store});

  final ClipStore store;

  /// Active filter title: category, collection, tag or source; falls back to
  /// the library-wide label when no filter is active.
  String get _activeTitle {
    final category = store.activeCategory;
    if (category != null) return category;
    final collection = store.activeCollection;
    if (collection != null) return collection;
    final tag = store.activeTag;
    if (tag != null) return '#$tag';
    final source = store.activeSource;
    if (source != null) return source;
    return '全部剪藏';
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        AppSpacing.md,
        AppSpacing.md,
        AppSpacing.md,
        AppSpacing.sm,
      ),
      child: Row(
        children: [
          Text(_activeTitle, style: AppTextStyles.titleMd),
          const SizedBox(width: AppSpacing.sm),
          Container(
            padding: const EdgeInsets.symmetric(
              horizontal: AppSpacing.sm,
              vertical: 2,
            ),
            decoration: BoxDecoration(
              color: AppColors.surfaceContainer,
              borderRadius: BorderRadius.circular(AppRadius.sm),
            ),
            child: Text(
              '${store.filtered.length}',
              style: AppTextStyles.monoSm.copyWith(
                color: AppColors.onSurfaceVariant,
              ),
            ),
          ),
          const Spacer(),
          PopupMenuButton<String>(
            tooltip: '筛选来源',
            onSelected: (value) => value == '__all'
                ? store.setSourceFilter(null)
                : store.setSourceFilter(value),
            itemBuilder: (context) => [
              const PopupMenuItem(value: '__all', child: Text('全部来源')),
              for (final entry in store.sourceCounts.entries)
                PopupMenuItem(
                  value: entry.key,
                  child: Text('${entry.key} · ${entry.value}'),
                ),
            ],
            icon: const Icon(Icons.filter_list, size: 18),
          ),
          AppIconButton(
            icon: Icons.sort,
            tooltip: '排序：${_sortLabel(store.sortOrder)}',
            onPressed: store.cycleSortOrder,
          ),
        ],
      ),
    );
  }

  static String _sortLabel(SortOrder order) => switch (order) {
        SortOrder.newest => '最新优先',
        SortOrder.oldest => '最早优先',
        SortOrder.title => '标题 A–Z',
        SortOrder.source => '来源 A–Z',
      };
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
      chips.add(TagChip(label: tag, onRemove: () => store.setTagFilter(null)));
    }
    final collection = store.activeCollection;
    if (collection != null) {
      chips.add(
        TagChip(
          label: collection,
          onRemove: () => store.setCollectionFilter(null),
        ),
      );
    }
    final category = store.activeCategory;
    if (category != null) {
      chips.add(
        TagChip(
          label: category,
          onRemove: () => store.setCategoryFilter(null),
        ),
      );
    }
    final source = store.activeSource;
    if (source != null) {
      chips.add(
        TagChip(label: source, onRemove: () => store.setSourceFilter(null)),
      );
    }
    if (chips.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        AppSpacing.md,
        0,
        AppSpacing.md,
        AppSpacing.xs,
      ),
      child: Wrap(
        spacing: AppSpacing.sm,
        runSpacing: AppSpacing.xs,
        children: chips,
      ),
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
            SizedBox(height: AppSpacing.sm),
            Text('选择一条剪藏查看详情', style: TextStyle(color: Colors.grey)),
          ],
        ),
      );
    }
    return ItemDetailPage(
      key: ValueKey<String>(selectedId!),
      store: store,
      itemId: selectedId!,
      embedded: true,
    );
  }
}

class _ClipCard extends StatelessWidget {
  const _ClipCard({
    super.key,
    required this.item,
    required this.onTap,
    required this.selected,
  });

  final ClipItem item;
  final VoidCallback onTap;
  final bool selected;

  @override
  Widget build(BuildContext context) {
    final excerpt = item.excerpt?.trim() ?? '';
    final pending = item.enrichmentPending;
    final failed = item.enrichmentFailed;
    final errorDetail = failed ? item.enrichmentErrorDetail : '';
    return AppCard(
      selected: selected,
      onTap: onTap,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              SourceBadge(
                label: ClipStore.sourceLabel(item),
                icon: Icons.public_outlined,
              ),
              if (pending || failed) ...[
                const SizedBox(width: AppSpacing.sm),
                SourceBadge(
                  label: pending ? '待整理' : '整理失败',
                  icon: pending ? Icons.hourglass_top_outlined : Icons.error_outline,
                ),
              ],
              const Spacer(),
              Text(
                formatClipTime(item.clippedAt),
                style: AppTextStyles.monoSm.copyWith(
                  color: AppColors.onSurfaceVariant,
                ),
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.sm),
          Text(
            item.title,
            style: AppTextStyles.titleSm,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
          ),
          if (excerpt.isNotEmpty) ...[
            const SizedBox(height: AppSpacing.xs),
            Text(
              excerpt,
              style: AppTextStyles.bodySm.copyWith(
                color: AppColors.onSurfaceVariant,
              ),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
            ),
          ],
          if (errorDetail.isNotEmpty) ...[
            const SizedBox(height: AppSpacing.xs),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(
                  Icons.error_outline,
                  size: 14,
                  color: AppColors.error,
                ),
                const SizedBox(width: AppSpacing.xs),
                Expanded(
                  child: Text(
                    errorDetail,
                    style: AppTextStyles.bodySm.copyWith(color: AppColors.error),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ],
            ),
          ],
          if (item.tagIds.isNotEmpty) ...[
            const SizedBox(height: AppSpacing.sm),
            Wrap(
              spacing: AppSpacing.sm,
              runSpacing: AppSpacing.xs,
              children: [
                for (final tag in item.tagIds) TagChip(label: '#$tag'),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

class _SyncStatusBadge extends StatelessWidget {
  const _SyncStatusBadge({required this.store});

  final ClipStore store;

  @override
  Widget build(BuildContext context) {
    final (String label, IconData icon, bool success, VoidCallback? onTap) =
        switch (store.syncStatus) {
      SyncStatus.synced => ('已同步', Icons.cloud_done, true, null),
      SyncStatus.syncing => ('同步中', Icons.sync, false, null),
      SyncStatus.pending => ('仅本地', Icons.cloud_upload_outlined, false, null),
      SyncStatus.failed => (
          '失败 · 点击重试',
          Icons.error_outline,
          false,
          () => store.load(),
        ),
    };
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(AppRadius.sm),
      child: StatusBadge(label: label, icon: icon, success: success),
    );
  }
}
