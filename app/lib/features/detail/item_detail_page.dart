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

  @override
  Widget build(BuildContext context) {
    final item = _item;
    return Scaffold(
      appBar: AppBar(
        title: const Text('详情'),
        actions: [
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
