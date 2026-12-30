import 'package:material_ui/material_ui.dart';
import 'package:go_router/go_router.dart';

import '../../app/theme.dart';
import '../../state/clip_store.dart';
import '../labels/label_filter.dart';

class CollectionsPage extends StatefulWidget {
  const CollectionsPage({super.key, required this.store, this.onApplied});

  final ClipStore store;

  /// Called after a collection / category filter is applied when the page is
  /// embedded in the home content pane; null (standalone routed screen) falls
  /// back to popping the route.
  final VoidCallback? onApplied;

  /// Keeps labels whose name matches the trimmed query case-insensitively.
  /// Every whitespace-separated query token must appear as a substring; an
  /// empty query returns the input unchanged. Exposed for unit testing
  /// alongside the page's list rendering.
  static Map<String, int> filterByName(Map<String, int> counts, String query) =>
      filterLabelCounts(counts, query);

  /// Keeps AI category paths matching the trimmed query case-insensitively;
  /// all query tokens must match. Empty query returns the input unchanged.
  static List<String> filterPaths(List<String> paths, String query) {
    return paths
        .where((p) => matchesAllTokens(p, query))
        .toList(growable: false);
  }

  /// Stable case-insensitive alphabetical ordering for filtered category
  /// paths.
  static List<String> sortPaths(List<String> paths) =>
      [...paths]..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));

  @override
  State<CollectionsPage> createState() => _CollectionsPageState();
}

class _CollectionsPageState extends State<CollectionsPage> {
  final _controller = TextEditingController();
  String _query = '';

  ClipStore get store => widget.store;

  /// Embedded pages render directly inside the home content pane and must not
  /// wrap themselves in another [Scaffold] / [AppBar]; standalone routed
  /// screens keep their own scaffold chrome.
  bool get _embedded => widget.onApplied != null;

  Future<void> _renameCollection(BuildContext context, String oldName) async {
    final controller = TextEditingController(text: oldName);
    final next = await showDialog<String>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('重命名集合'),
        content: TextField(
          controller: controller,
          autofocus: true,
          decoration: const InputDecoration(hintText: '集合名称'),
          onSubmitted: (value) => Navigator.pop(dialogContext, value.trim()),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, controller.text.trim()),
            child: const Text('保存'),
          ),
        ],
      ),
    );
    if (next == null || next.isEmpty || next == oldName) return;
    await store.renameCollection(oldName, next);
  }

  Future<void> _deleteCollection(BuildContext context, String name) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('删除集合？'),
        content: Text('将从所有条目中解除「$name」的关联，条目本身不会被删除。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('删除'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    await store.deleteCollection(name);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Widget _buildBody(BuildContext context) {
    return AnimatedBuilder(
      animation: store,
      builder: (context, _) {
        final collections = sortLabelCounts(
          CollectionsPage.filterByName(store.collectionCounts, _query).entries,
        );
        final paths = CollectionsPage.sortPaths(
          CollectionsPage.filterPaths(store.categoryPaths, _query),
        );
        final hasAny = collections.isNotEmpty || paths.isNotEmpty;

        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (_embedded)
              Padding(
                padding: const EdgeInsets.fromLTRB(
                  AppSpacing.lg,
                  AppSpacing.md,
                  AppSpacing.lg,
                  AppSpacing.xs,
                ),
                child: Row(
                  children: [
                    Text('集合', style: AppTextStyles.titleMd),
                    const SizedBox(width: AppSpacing.sm),
                    Text(
                      '${collections.length + paths.length}',
                      style: AppTextStyles.monoSm.copyWith(
                        color: AppColors.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
            Padding(
              padding: const EdgeInsets.fromLTRB(
                AppSpacing.lg,
                AppSpacing.sm,
                AppSpacing.lg,
                AppSpacing.sm,
              ),
              child: TextField(
                controller: _controller,
                onChanged: (value) => setState(() => _query = value),
                decoration: InputDecoration(
                  hintText: '搜索集合或分类名称...',
                  prefixIcon: const Icon(Icons.search, size: 20),
                  suffixIcon: _query.isEmpty
                      ? null
                      : IconButton(
                          tooltip: '清除搜索',
                          icon: const Icon(Icons.clear, size: 18),
                          onPressed: () {
                            _controller.clear();
                            setState(() => _query = '');
                          },
                        ),
                  isDense: true,
                ),
              ),
            ),
            Expanded(
              child: !hasAny
                  ? Center(
                      child: Text(
                        '无匹配集合',
                        style: AppTextStyles.bodySm.copyWith(
                          color: AppColors.onSurfaceVariant,
                        ),
                      ),
                    )
                  : ListView(
                      children: [
                        if (collections.isNotEmpty) ...[
                          Padding(
                            padding: const EdgeInsets.fromLTRB(
                              AppSpacing.lg,
                              AppSpacing.md,
                              AppSpacing.lg,
                              AppSpacing.sm,
                            ),
                            child: Text(
                              '我的集合',
                              style: AppTextStyles.titleSm,
                            ),
                          ),
                          for (final entry in collections)
                            Builder(
                              builder: (context) {
                                final active =
                                    store.activeCollection == entry.key;
                                return ListTile(
                                  selected: active,
                                  selectedTileColor: AppColors.surfaceLow,
                                  leading: Icon(
                                    Icons.folder_outlined,
                                    color: active
                                        ? AppColors.primary
                                        : AppColors.onSurfaceVariant,
                                  ),
                                  title: Text(
                                    entry.key,
                                    style: AppTextStyles.bodyMd,
                                  ),
                                  trailing: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Text(
                                        '${entry.value}',
                                        style: AppTextStyles.monoSm.copyWith(
                                          color: AppColors.onSurfaceVariant,
                                        ),
                                      ),
                                      PopupMenuButton<String>(
                                        onSelected: (action) {
                                          if (action == 'rename') {
                                            _renameCollection(
                                                context, entry.key);
                                          } else if (action == 'delete') {
                                            _deleteCollection(
                                                context, entry.key);
                                          }
                                        },
                                        itemBuilder: (menuContext) => const [
                                          PopupMenuItem(
                                            value: 'rename',
                                            child: ListTile(
                                              leading: Icon(
                                                  Icons.edit_outlined),
                                              title: Text('重命名'),
                                            ),
                                          ),
                                          PopupMenuItem(
                                            value: 'delete',
                                            child: ListTile(
                                              leading: Icon(
                                                  Icons.delete_outline),
                                              title: Text('删除'),
                                            ),
                                          ),
                                        ],
                                      ),
                                    ],
                                  ),
                                  onTap: () {
                                    // Tap the active collection again to clear
                                    // the filter.
                                    if (store.activeCollection == entry.key) {
                                      store.setCollectionFilter(null);
                                    } else {
                                      store.setCollectionFilter(entry.key);
                                    }
                                    final applied = widget.onApplied;
                                    if (applied != null) {
                                      applied();
                                    } else {
                                      context.pop();
                                    }
                                  },
                                );
                              },
                            ),
                        ],
                        if (paths.isNotEmpty) ...[
                          Padding(
                            padding: const EdgeInsets.fromLTRB(
                              AppSpacing.lg,
                              AppSpacing.md,
                              AppSpacing.lg,
                              AppSpacing.sm,
                            ),
                            child: Text(
                              'AI 分类',
                              style: AppTextStyles.titleSm,
                            ),
                          ),
                          for (final path in paths)
                            Builder(
                              builder: (context) {
                                final active = store.activeCategory == path;
                                return ListTile(
                                  selected: active,
                                  selectedTileColor: AppColors.surfaceLow,
                                  leading: Icon(
                                    Icons.category_outlined,
                                    color: active
                                        ? AppColors.primary
                                        : AppColors.onSurfaceVariant,
                                  ),
                                  title: Text(
                                    path,
                                    style: AppTextStyles.bodyMd,
                                  ),
                                  onTap: () {
                                    // Tap the active category again to clear
                                    // the filter.
                                    if (store.activeCategory == path) {
                                      store.setCategoryFilter(null);
                                    } else {
                                      store.setCategoryFilter(path);
                                    }
                                    final applied = widget.onApplied;
                                    if (applied != null) {
                                      applied();
                                    } else {
                                      context.pop();
                                    }
                                  },
                                );
                              },
                            ),
                        ],
                      ],
                    ),
            ),
          ],
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final body = _buildBody(context);
    if (_embedded) return body;
    return Scaffold(
      appBar: AppBar(title: const Text('集合')),
      body: body,
    );
  }
}
