import 'package:material_ui/material_ui.dart';
import 'package:go_router/go_router.dart';
import '../../state/clip_store.dart';

class TagsPage extends StatelessWidget {
  const TagsPage({super.key, required this.store});

  final ClipStore store;

  Future<void> _renameTag(BuildContext context, String oldTag) async {
    final controller = TextEditingController(text: oldTag);
    final next = await showDialog<String>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('重命名标签'),
        content: TextField(
          controller: controller,
          autofocus: true,
          decoration: const InputDecoration(hintText: '标签名称'),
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
    if (next == null || next.isEmpty || next == oldTag) return;
    await store.renameTag(oldTag, next);
  }

  Future<void> _deleteTag(BuildContext context, String tag) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('删除标签？'),
        content: Text('将从所有条目中解除「$tag」的关联，条目本身不会被删除。'),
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
    await store.deleteTag(tag);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('标签')),
      body: AnimatedBuilder(
        animation: store,
        builder: (context, _) {
          final entries = store.tagCounts.entries.toList()
            ..sort((a, b) {
              final byCount = b.value.compareTo(a.value);
              return byCount != 0
                  ? byCount
                  : a.key.toLowerCase().compareTo(b.key.toLowerCase());
            });
          if (entries.isEmpty) {
            return const Center(child: Text('暂无标签'));
          }
          return ListView.separated(
            itemCount: entries.length,
            itemBuilder: (context, i) {
              final entry = entries[i];
              return ListTile(
                leading: const Icon(Icons.label_outline),
                title: Text(entry.key),
                trailing: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text('${entry.value}'),
                    PopupMenuButton<String>(
                      onSelected: (action) {
                        if (action == 'rename') {
                          _renameTag(context, entry.key);
                        } else if (action == 'delete') {
                          _deleteTag(context, entry.key);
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
                  // Tap the active tag again to clear the filter.
                  if (store.activeTag == entry.key) {
                    store.setTagFilter(null);
                  } else {
                    store.setTagFilter(entry.key);
                  }
                  context.pop();
                },
              );
            },
            separatorBuilder: (_, _) => const Divider(height: 1),
          );
        },
      ),
    );
  }
}
