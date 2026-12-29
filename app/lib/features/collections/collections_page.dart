import 'package:material_ui/material_ui.dart';
import 'package:go_router/go_router.dart';
import '../../state/clip_store.dart';

class CollectionsPage extends StatelessWidget {
  const CollectionsPage({super.key, required this.store});

  final ClipStore store;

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
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('集合')),
      body: AnimatedBuilder(
        animation: store,
        builder: (context, _) {
          final collections = store.collectionCounts.entries.toList()
            ..sort((a, b) {
              final byCount = b.value.compareTo(a.value);
              return byCount != 0
                  ? byCount
                  : a.key.toLowerCase().compareTo(b.key.toLowerCase());
            });
          final paths = store.categoryPaths;
          if (collections.isEmpty && paths.isEmpty) {
            return const Center(child: Text('暂无集合'));
          }
          return ListView(
            children: [
              if (collections.isNotEmpty) ...[
                const Padding(
                  padding: EdgeInsets.fromLTRB(16, 16, 16, 8),
                  child: Text('我的集合',
                      style: TextStyle(fontWeight: FontWeight.w600)),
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
                      context.pop();
                    },
                  ),
              ],
              if (paths.isNotEmpty) ...[
                const Padding(
                  padding: EdgeInsets.fromLTRB(16, 16, 16, 8),
                  child: Text('AI 分类',
                      style: TextStyle(fontWeight: FontWeight.w600)),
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
                      context.pop();
                    },
                  ),
              ],
            ],
          );
        },
      ),
    );
  }
}
