import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import '../../data/models/clip_item.dart';
import '../../state/clip_store.dart';

class HomePage extends StatefulWidget {
  const HomePage({super.key, required this.store});

  final ClipStore store;

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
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
        title: const Text('Weaveclip · 织藏'),
        actions: [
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
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.all(12),
            child: TextField(
              decoration: const InputDecoration(
                hintText: '搜索标题、摘要、正文、标签...',
                prefixIcon: Icon(Icons.search),
                border: OutlineInputBorder(),
              ),
              onChanged: store.setQuery,
            ),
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
                  return const Center(
                    child: Text('还没有剪藏内容，点右下角添加链接'),
                  );
                }
                return ListView.separated(
                  itemCount: items.length,
                  itemBuilder: (context, i) => _ClipTile(
                    item: items[i],
                    onTap: () => context.push('/item/${items[i].id}'),
                  ),
                  separatorBuilder: (_, __) => const Divider(height: 1),
                );
              },
            ),
          ),
        ],
      ),
      floatingActionButton: FloatingActionButton(
        onPressed: () => context.push('/capture'),
        child: const Icon(Icons.add_link),
      ),
    );
  }
}

class _ClipTile extends StatelessWidget {
  const _ClipTile({required this.item, required this.onTap});

  final ClipItem item;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return ListTile(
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
