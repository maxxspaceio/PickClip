import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';

import '../../app/ui/pick_components.dart';
import '../../app/window/app_window_controller.dart';
import '../../core/utils/clip_format.dart';
import '../../core/utils/share_text.dart';
import '../../data/models/clip_item.dart';
import '../../state/clip_store.dart';
import '../collections/collections_page.dart';
import '../detail/item_detail_page.dart';
import '../detail/reader_meta.dart';
import '../quick_panel/quick_panel.dart';
import '../tags/tags_page.dart';

/// Width threshold (logical pixels) above which the library renders as a
/// three-pane desktop workspace: rail · list · reading detail. Below it the
/// list takes the whole screen and detail opens as a pushed route.
const double _kWideLayoutWidth = 1024;

/// Remaining scroll distance below which the next page is disclosed.
const double _loadMoreThreshold = 240;

class HomePage extends StatefulWidget {
  const HomePage({super.key, required this.store, this.windowController});

  final ClipStore store;

  /// Injected desktop window controller. Tests pass a [NoopWindowController];
  /// production builds default to [WindowManagerController].
  final AppWindowController? windowController;

  @override
  State<HomePage> createState() => _HomePageState();
}

/// Main content panes switched in place from the sidebar rail / drawer.
/// Global search is excluded: it opens the standalone search screen only
/// through the top titlebar search field (or Ctrl+K).
enum _HomePane { library, tags, collections }

class _HomePageState extends State<HomePage> {
  String? _selectedId;
  _HomePane _pane = _HomePane.library;
  late final AppWindowController _windowController =
      widget.windowController ?? WindowManagerController();

  @override
  void initState() {
    super.initState();
    widget.store.load();
  }

  void _selectPane(_HomePane pane) {
    setState(() {
      _pane = pane;
      if (pane == _HomePane.library) widget.store.clearFilters();
    });
  }

  Widget _paneBody(ClipStore store, {required bool wide}) {
    switch (_pane) {
      case _HomePane.library:
        return _LibraryPane(
          store: store,
          selectedId: _selectedId,
          onSelect: (item) => wide
              ? setState(() => _selectedId = item.id)
              : context.push('/item/${item.id}'),
        );
      case _HomePane.tags:
        return TagsPage(
          store: store,
          onApplied: () => _selectPane(_HomePane.library),
        );
      case _HomePane.collections:
        return CollectionsPage(
          store: store,
          onApplied: () => _selectPane(_HomePane.library),
        );
    }
  }

  @override
  Widget build(BuildContext context) {
    final store = widget.store;
    return Scaffold(
      drawer: _HomeDrawer(
        store: store,
        pane: _pane,
        onSelect: _selectPane,
        onOpenSync: () => context.push('/sync-export'),
        onOpenSettings: () => context.push('/settings'),
      ),
      body: CallbackShortcuts(
        bindings: {
          const SingleActivator(LogicalKeyboardKey.keyK, control: true): () =>
              context.push('/search'),
        },
        child: Column(
          children: [
            _TitleBar(
              store: store,
              controller: _windowController,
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
                  if (!wide) return _paneBody(store, wide: false);
                  return Row(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      _HomeRail(
                        store: store,
                        pane: _pane,
                        onSelect: _selectPane,
                        onOpenSync: () => context.push('/sync-export'),
                        onOpenSettings: () => context.push('/settings'),
                      ),
                      Expanded(flex: 5, child: _paneBody(store, wide: true)),
                      if (_pane == _HomePane.library)
                        Expanded(
                          flex: 6,
                          child: _DetailPane(
                            store: store,
                            selectedId: _selectedId,
                            onOpenItem: (id) =>
                                setState(() => _selectedId = id),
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
              onNewClip: () => context.push('/capture'),
              onOpenDrawer: () => Scaffold.of(context).openDrawer(),
            )
          : null,
    );
  }
}

/// Primary destinations for the narrow-screen bottom navigation bar.
/// Global search lives only in the top titlebar search field; the search
/// destination is intentionally absent here.
class _HomeBottomNav extends StatelessWidget {
  const _HomeBottomNav({
    required this.onHome,
    required this.onNewClip,
    required this.onOpenDrawer,
  });

  final VoidCallback onHome;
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
            onNewClip();
          case 2:
            onOpenDrawer();
        }
      },
    );
  }
}

/// Full destination list for the narrow-screen drawer. Tags and collections
/// switch the main content pane in place (same as the wide-screen rail);
/// sync/export and settings open as standalone pushed routes. Global search
/// has no drawer entry: it opens only from the top titlebar search field.
class _HomeDrawer extends StatelessWidget {
  const _HomeDrawer({
    required this.store,
    required this.pane,
    required this.onSelect,
    required this.onOpenSync,
    required this.onOpenSettings,
  });

  final ClipStore store;
  final _HomePane pane;
  final ValueChanged<_HomePane> onSelect;
  final VoidCallback onOpenSync;
  final VoidCallback onOpenSettings;

  void _closeAndSelect(BuildContext context, _HomePane pane) {
    onSelect(pane);
    Navigator.of(context).pop();
  }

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
            selected: pane == _HomePane.library,
            onTap: () => _closeAndSelect(context, _HomePane.library),
          ),
          ListTile(
            leading: const Icon(Icons.label_outline),
            title: const Text('标签'),
            selected: pane == _HomePane.tags,
            onTap: () => _closeAndSelect(context, _HomePane.tags),
          ),
          ListTile(
            leading: const Icon(Icons.folder_outlined),
            title: const Text('集合'),
            selected: pane == _HomePane.collections,
            onTap: () => _closeAndSelect(context, _HomePane.collections),
          ),
          ListTile(
            leading: const Icon(Icons.sync_alt_outlined),
            title: const Text('同步与导入导出'),
            onTap: () {
              Navigator.of(context).pop();
              onOpenSync();
            },
          ),
          ListTile(
            leading: const Icon(Icons.settings_outlined),
            title: const Text('设置'),
            onTap: () {
              Navigator.of(context).pop();
              onOpenSettings();
            },
          ),
        ],
      ),
    );
  }
}

/// Shared desktop titlebar: brand block (drag-to-move area), knowledge-base
/// chip, sync badge, search trigger, primary "新建剪藏" action, and the
/// built-in minimize / maximize-restore / close window controls. The native
/// caption frame is hidden by the window manager; these buttons replace it.
class _TitleBar extends StatefulWidget {
  const _TitleBar({
    required this.store,
    required this.controller,
    required this.onSearch,
    required this.onNewClip,
    required this.onQuickCapture,
  });

  final ClipStore store;
  final AppWindowController controller;
  final VoidCallback onSearch;
  final VoidCallback onNewClip;
  final VoidCallback onQuickCapture;

  @override
  State<_TitleBar> createState() => _TitleBarState();
}

class _TitleBarState extends State<_TitleBar> {
  late final AppWindowController _controller = widget.controller;
  bool _maximized = false;

  @override
  void initState() {
    super.initState();
    _controller.onMaximizedChanged((maximized) {
      if (!mounted) return;
      setState(() => _maximized = maximized);
    });
    _controller.initialize();
  }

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
          // Logo + title only: this block starts a window drag. The knowledge
          // chip, sync badge, search field and action buttons outside it do
          // not participate in dragging.
          GestureDetector(
            behavior: HitTestBehavior.translucent,
            onPanStart: (_) => _controller.startDrag(),
            onDoubleTap: () => _controller.toggleMaximize(),
            child: Row(
              mainAxisSize: MainAxisSize.min,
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
              ],
            ),
          ),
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
          _SyncStatusBadge(store: widget.store),
          const SizedBox(width: AppSpacing.md),
          Expanded(
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 448),
                child: _SearchTrigger(onTap: widget.onSearch),
              ),
            ),
          ),
          const SizedBox(width: AppSpacing.md),
          if (!compact)
            AppIconButton(
              icon: Icons.bolt_outlined,
              tooltip: '快捷剪藏',
              onPressed: widget.onQuickCapture,
            )
          else
            PopupMenuButton<String>(
              tooltip: '更多操作',
              onSelected: (_) => widget.onQuickCapture(),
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
            onPressed: widget.onNewClip,
          ),
          const SizedBox(width: AppSpacing.xs),
          _WindowCaptionControls(
            controller: _controller,
            maximized: _maximized,
          ),
        ],
      ),
    );
  }
}

/// Built-in window caption buttons rendered inside the Flutter title bar:
/// minimize, maximize / restore, close. Hover and pressed states reuse the
/// theme surface tokens; the close button highlights with the error token.
class _WindowCaptionControls extends StatelessWidget {
  const _WindowCaptionControls({
    required this.controller,
    required this.maximized,
  });

  final AppWindowController controller;
  final bool maximized;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        _CaptionControlButton(
          icon: Icons.minimize,
          tooltip: '最小化',
          onPressed: () => controller.minimize(),
        ),
        _CaptionControlButton(
          icon: maximized ? Icons.unfold_more : Icons.crop_square,
          tooltip: maximized ? '还原' : '最大化',
          onPressed: () => controller.toggleMaximize(),
        ),
        _CaptionControlButton(
          icon: Icons.close,
          tooltip: '关闭',
          isClose: true,
          onPressed: () => controller.closeWindow(),
        ),
      ],
    );
  }
}

class _CaptionControlButton extends StatelessWidget {
  const _CaptionControlButton({
    required this.icon,
    required this.tooltip,
    required this.onPressed,
    this.isClose = false,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback onPressed;
  final bool isClose;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip,
      child: InkWell(
        onTap: onPressed,
        borderRadius: BorderRadius.circular(AppRadius.sm),
        hoverColor: isClose ? AppColors.errorContainer : AppColors.surfaceContainer,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 12),
          child: Icon(
            icon,
            size: 16,
            color: isClose ? AppColors.onSurface : AppColors.onSurfaceVariant,
          ),
        ),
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
    required this.pane,
    required this.onSelect,
    required this.onOpenSync,
    required this.onOpenSettings,
  });

  final ClipStore store;
  final _HomePane pane;
  final ValueChanged<_HomePane> onSelect;
  final VoidCallback onOpenSync;
  final VoidCallback onOpenSettings;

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
          return ListView(
            padding: const EdgeInsets.all(AppSpacing.md),
            children: [
              RailNavItem(
                icon: Icons.inbox_outlined,
                label: '全部剪藏',
                count: '$total',
                active: pane == _HomePane.library,
                onTap: () => onSelect(_HomePane.library),
              ),
              const SizedBox(height: AppSpacing.xs),
              RailNavItem(
                icon: Icons.label_outlined,
                label: '标签',
                active: pane == _HomePane.tags,
                onTap: () => onSelect(_HomePane.tags),
              ),
              const SizedBox(height: AppSpacing.xs),
              RailNavItem(
                icon: Icons.folder_outlined,
                label: '集合',
                active: pane == _HomePane.collections,
                onTap: () => onSelect(_HomePane.collections),
              ),
              const SizedBox(height: AppSpacing.xs),
              RailNavItem(
                icon: Icons.sync_alt_outlined,
                label: '同步与导入导出',
                onTap: onOpenSync,
              ),
              const SizedBox(height: AppSpacing.xs),
              RailNavItem(
                icon: Icons.settings_outlined,
                label: '设置',
                onTap: onOpenSettings,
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
            tooltip: '筛选状态',
            onSelected: (value) => switch (value) {
              'pending' => store.setStatusFilter(ItemStatusFilter.pending),
              'failed' => store.setStatusFilter(ItemStatusFilter.failed),
              'ready' => store.setStatusFilter(ItemStatusFilter.ready),
              _ => store.setStatusFilter(null),
            },
            itemBuilder: (context) => const [
              PopupMenuItem(value: '__all', child: Text('全部状态')),
              PopupMenuItem(value: 'pending', child: Text('待整理')),
              PopupMenuItem(value: 'failed', child: Text('整理失败')),
              PopupMenuItem(value: 'ready', child: Text('已就绪')),
            ],
            icon: const Icon(Icons.verified_outlined, size: 18),
          ),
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
        SortOrder.clipped => '剪藏时间',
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
    final status = store.activeStatusFilter;
    if (status != null) {
      chips.add(
        TagChip(
          label: switch (status) {
            ItemStatusFilter.pending => '待整理',
            ItemStatusFilter.failed => '整理失败',
            ItemStatusFilter.ready => '已就绪',
          },
          onRemove: () => store.setStatusFilter(null),
        ),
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
  const _DetailPane({
    required this.store,
    required this.selectedId,
    required this.onOpenItem,
  });

  final ClipStore store;
  final String? selectedId;
  final ValueChanged<String> onOpenItem;

  @override
  Widget build(BuildContext context) {
    if (selectedId == null) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.menu_open_outlined, size: 40, color: AppColors.onSurfaceVariant),
            SizedBox(height: AppSpacing.sm),
            Text('选择一条剪藏查看详情', style: AppTextStyles.bodySm.copyWith(color: AppColors.onSurfaceVariant)),
          ],
        ),
      );
    }
    return ItemDetailPage(
      key: ValueKey<String>(selectedId!),
      store: store,
      itemId: selectedId!,
      embedded: true,
      onOpenItem: onOpenItem,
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
    final excerpt = ReaderMeta.summaryExcerpt(item);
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
