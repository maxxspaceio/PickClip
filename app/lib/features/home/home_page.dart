import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';

import '../../app/ui/pick_components.dart';
import '../../core/utils/share_text.dart';
import '../../data/models/clip_item.dart';
import '../../state/clip_store.dart';
import '../detail/item_detail_page.dart';
import '../quick_panel/quick_panel.dart';

/// Width threshold (logical pixels) above which the library renders as a
/// three-pane desktop workspace: rail · list · reading detail. Below it the
/// list takes the whole screen and detail opens as a pushed route.
const double _kWideLayoutWidth = 1024;

/// Formats a clip timestamp the way the Stitch list cards show it: HH:mm on
/// the same day, otherwise MM-dd. Pure function exposed for unit testing.
String formatClipTime(DateTime value) {
  final local = value.toLocal();
  final now = DateTime.now();
  String two(int n) => n.toString().padLeft(2, '0');
  final sameDay =
      local.year == now.year &&
      local.month == now.month &&
      local.day == now.day;
  if (sameDay) return '${two(local.hour)}:${two(local.minute)}';
  return '${two(local.month)}-${two(local.day)}';
}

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
                      _HomeRail(
                        store: store,
                        onOpenSearch: () => context.push('/search'),
                        onOpenSync: () => context.push('/settings'),
                      ),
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
                const Icon(
                  Icons.expand_more,
                  size: 14,
                  color: AppColors.onSurfaceVariant,
                ),
              ],
            ),
          ),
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
          AppIconButton(
            icon: Icons.bolt_outlined,
            tooltip: '快捷剪藏',
            onPressed: onQuickCapture,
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
  const _HomeRail({
    required this.store,
    required this.onOpenSearch,
    required this.onOpenSync,
  });

  final ClipStore store;
  final VoidCallback onOpenSearch;
  final VoidCallback onOpenSync;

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
                label: '全局搜索与分类',
                onTap: onOpenSearch,
              ),
              const SizedBox(height: AppSpacing.xs),
              RailNavItem(
                icon: Icons.sync_alt_outlined,
                label: '同步与导入导出',
                onTap: onOpenSync,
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
                  onTap: () => store.setCollectionFilter(path),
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
              hintText: '搜索标题、摘要、正文、标签...',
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
                  padding: const EdgeInsets.all(AppSpacing.md),
                  itemCount: items.length,
                  separatorBuilder: (_, _) =>
                      const SizedBox(height: AppSpacing.sm),
                  itemBuilder: (context, i) => _ClipCard(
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
          Text('全部剪藏', style: AppTextStyles.titleMd),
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
      store: store,
      itemId: selectedId!,
      embedded: true,
    );
  }
}

class _ClipCard extends StatelessWidget {
  const _ClipCard({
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
    final (String label, IconData icon, bool success) = switch (store.syncStatus) {
      SyncStatus.synced => ('已同步', Icons.cloud_done, true),
      SyncStatus.syncing => ('同步中', Icons.sync, false),
      SyncStatus.pending => ('待上传', Icons.cloud_upload_outlined, false),
      SyncStatus.failed => ('同步失败', Icons.error_outline, false),
    };
    return StatusBadge(label: label, icon: icon, success: success);
  }
}
