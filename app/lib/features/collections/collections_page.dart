import 'package:material_ui/material_ui.dart';
import 'package:go_router/go_router.dart';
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

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('集合')),
      body: AnimatedBuilder(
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
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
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
                    border: const OutlineInputBorder(),
                  ),
                ),
              ),
              Expanded(
                child: !hasAny
                    ? const Center(child: Text('无匹配集合'))
                    : ListView(
                        children: [
                          if (collections.isNotEmpty) ...[
                            const Padding(
                              padding: EdgeInsets.fromLTRB(16, 16, 16, 8),
                              child: Text('我的集合',
                                  style:
                                      TextStyle(fontWeight: FontWeight.w600)),
                            ),
                            for (final entry in collections)
                              ListTile(
                                leading: const Icon(Icons.folder_outlined),
                                title: Text(entry.key),
                                trailing: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Text('${entry.value}'),
                                    PopupMenuButton<String>(
                                      onSelected: (action) {
                                        if (action == 'rename') {
                                          _renameCollection(context, entry.key);
                                        } else if (action == 'delete') {
                                          _deleteCollection(context, entry.key);
                                        }
                                      },
                                      itemBuilder: (menuContext) => const [
                                        PopupMenuItem(
                                          value: 'rename',
                                          child: ListTile(
                                            leading: Icon(Icons.edit_outlined),
                                            title: Text('重命名'),
                                          ),
                                        ),
                                        PopupMenuItem(
                                          value: 'delete',
                                          child: ListTile(
                                            leading: Icon(Icons.delete_outline),
                                            title: Text('删除'),
                                          ),
                                        ),
                                      ],
                                    ),
                                  ],
                                ),
                                onTap: () {
                                  // Tap the active collection again to clear the filter.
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
                              ),
                          ],
                          if (paths.isNotEmpty) ...[
                            const Padding(
                              padding: EdgeInsets.fromLTRB(16, 16, 16, 8),
                              child: Text('AI 分类',
                                  style:
                                      TextStyle(fontWeight: FontWeight.w600)),
                            ),
                            for (final path in paths)
                              ListTile(
                                leading: const Icon(Icons.category_outlined),
                                title: Text(path),
                                onTap: () {
                                  // Tap the active category again to clear the filter.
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
                              ),
                          ],
                        ],
                      ),
              ),
            ],
          );
        },
      ),
    );
  }
}
