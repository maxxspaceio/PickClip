import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import '../../data/models/clip_item.dart';
import '../../state/clip_store.dart';

class ItemDetailPage extends StatefulWidget {
  const ItemDetailPage({super.key, required this.store, required this.itemId});

  final ClipStore store;
  final String itemId;

  @override
  State<ItemDetailPage> createState() => _ItemDetailPageState();
}

class _ItemDetailPageState extends State<ItemDetailPage> {
  ClipItem? _item;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final item = await widget.store.getById(widget.itemId);
    if (mounted) setState(() => _item = item);
  }

  /// Bottom sheet to toggle existing collections or create a new one.
  Future<void> _editCollections() async {
    final item = _item;
    if (item == null) return;
    final selected = <String>{...item.collectionIds};
    final existing = widget.store.collectionNames;
    final controller = TextEditingController();
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (sheetContext) {
        return StatefulBuilder(
          builder: (sheetContext, setSheet) {
            return Padding(
              padding: EdgeInsets.only(
                left: 16,
                right: 16,
                top: 16,
                bottom: MediaQuery.of(sheetContext).viewInsets.bottom + 16,
              ),
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text('编辑集合',
                        style: TextStyle(
                            fontSize: 18, fontWeight: FontWeight.bold)),
                    const SizedBox(height: 12),
                    if (existing.isNotEmpty)
                      Wrap(
                        spacing: 8,
                        runSpacing: 4,
                        children: [
                          for (final name in existing)
                            FilterChip(
                              label: Text(name),
                              selected: selected.contains(name),
                              onSelected: (v) => setSheet(() {
                                v ? selected.add(name) : selected.remove(name);
                              }),
                            ),
                        ],
                      )
                    else
                      const Text('还没有集合，在下方新建一个',
                          style: TextStyle(color: Colors.grey)),
                    const SizedBox(height: 12),
                    Row(
                      children: [
                        Expanded(
                          child: TextField(
                            controller: controller,
                            decoration: const InputDecoration(
                              hintText: '新建集合名称',
                              border: OutlineInputBorder(),
                            ),
                            onSubmitted: (v) {
                              final n = v.trim();
                              if (n.isNotEmpty) {
                                setSheet(() => selected.add(n));
                                controller.clear();
                              }
                            },
                          ),
                        ),
                        IconButton(
                          icon: const Icon(Icons.add),
                          tooltip: '添加',
                          onPressed: () {
                            final n = controller.text.trim();
                            if (n.isNotEmpty) {
                              setSheet(() => selected.add(n));
                              controller.clear();
                            }
                          },
                        ),
                      ],
                    ),
                    const SizedBox(height: 16),
                    FilledButton(
                      onPressed: () async {
                        await widget.store
                            .setItemCollections(item.id, selected.toList());
                        if (sheetContext.mounted) Navigator.pop(sheetContext);
                        await _load();
                      },
                      child: const Text('保存'),
                    ),
                  ],
                ),
              ),
            );
          },
        );
      },
    );
  }

  /// Bottom sheet listing past revisions with a restore action.
  Future<void> _showHistory() async {
    final item = _item;
    if (item == null) return;
    final revisions = await widget.store.listRevisions(item.id);
    if (!mounted) return;
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (sheetContext) {
        return DraggableScrollableSheet(
          expand: false,
          initialChildSize: 0.6,
          maxChildSize: 0.9,
          builder: (sheetContext, scrollController) {
            return ListView(
              controller: scrollController,
              padding: const EdgeInsets.all(16),
              children: [
                const Text('历史版本',
                    style:
                        TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
                const SizedBox(height: 8),
                if (revisions.isEmpty)
                  const Padding(
                    padding: EdgeInsets.symmetric(vertical: 24),
                    child: Text('还没有历史版本，编辑后会自动留存。',
                        style: TextStyle(color: Colors.grey)),
                  )
                else
                  for (final rev in revisions)
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      leading: const Icon(Icons.history),
                      title: Text('版本 ${rev.revision}'),
                      subtitle: Text(
                        '${rev.createdAt.toLocal()} · ${rev.changedBy ?? '本地'}'
                        '${rev.snapshot['title'] != null ? ' · ${rev.snapshot['title']}' : ''}',
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                      trailing: TextButton(
                        onPressed: () async {
                          final confirmed = await showDialog<bool>(
                            context: sheetContext,
                            builder: (dialogContext) => AlertDialog(
                              title: const Text('恢复此版本？'),
                              content: Text(
                                  '将把当前内容替换为版本 ${rev.revision}，当前版本会先自动留存。'),
                              actions: [
                                TextButton(
                                  onPressed: () =>
                                      Navigator.pop(dialogContext, false),
                                  child: const Text('取消'),
                                ),
                                FilledButton(
                                  onPressed: () =>
                                      Navigator.pop(dialogContext, true),
                                  child: const Text('恢复'),
                                ),
                              ],
                            ),
                          );
                          if (confirmed != true) return;
                          await widget.store
                              .restoreRevision(item.id, rev.id);
                          if (sheetContext.mounted) Navigator.pop(sheetContext);
                          await _load();
                        },
                        child: const Text('恢复'),
                      ),
                    ),
              ],
            );
          },
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final item = _item;
    return Scaffold(
      appBar: AppBar(
        title: const Text('详情'),
        actions: [
          if (item != null)
            IconButton(
              tooltip: '历史版本',
              onPressed: _showHistory,
              icon: const Icon(Icons.history),
            ),
          if (item != null)
            IconButton(
              tooltip: '删除',
              onPressed: () async {
                await widget.store.delete(item.id);
                if (mounted) context.pop();
              },
              icon: const Icon(Icons.delete_outline),
            ),
        ],
      ),
      body: item == null
          ? const Center(child: CircularProgressIndicator())
          : ListView(
              padding: const EdgeInsets.all(16),
              children: [
                Text(item.title,
                    style: Theme.of(context).textTheme.headlineSmall),
                const SizedBox(height: 8),
                Text(item.url,
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(
                          color: Theme.of(context).colorScheme.primary,
                        )),
                const SizedBox(height: 12),
                if (item.siteName != null)
                  Text('站点：${item.siteName}'),
                if (item.author != null) Text('作者：${item.author}'),
                Text('剪藏时间：${item.clippedAt.toLocal()}'),
                if (item.categoryPath != null)
                  Text('分类：${item.categoryPath}'),
                const SizedBox(height: 12),
                if (item.tagIds.isNotEmpty)
                  Wrap(
                    spacing: 8,
                    children: item.tagIds.map((t) => Chip(label: Text(t))).toList(),
                  ),
                const SizedBox(height: 12),
                Row(
                  children: [
                    const Text('集合',
                        style: TextStyle(fontWeight: FontWeight.w600)),
                    const Spacer(),
                    TextButton.icon(
                      onPressed: _editCollections,
                      icon: const Icon(Icons.edit_outlined, size: 18),
                      label: const Text('编辑'),
                    ),
                  ],
                ),
                if (item.collectionIds.isNotEmpty)
                  Wrap(
                    spacing: 8,
                    children: item.collectionIds
                        .map((c) => Chip(
                              avatar: const Icon(Icons.folder_outlined, size: 16),
                              label: Text(c),
                            ))
                        .toList(),
                  )
                else
                  const Text('还没有加入集合',
                      style: TextStyle(color: Colors.grey)),
                if (item.excerpt != null && item.excerpt!.isNotEmpty) ...[
                  const SizedBox(height: 16),
                  Text('摘要', style: Theme.of(context).textTheme.titleMedium),
                  Text(item.excerpt!),
                ],
                if (item.content != null && item.content!.isNotEmpty) ...[
                  const SizedBox(height: 16),
                  Text('正文', style: Theme.of(context).textTheme.titleMedium),
                  SelectableText(item.content!),
                ],
              ],
            ),
    );
  }
}
