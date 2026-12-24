import 'package:material_ui/material_ui.dart';
import 'package:go_router/go_router.dart';
import '../../state/clip_store.dart';

class CollectionsPage extends StatelessWidget {
  const CollectionsPage({super.key, required this.store});

  final ClipStore store;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('集合')),
      body: AnimatedBuilder(
        animation: store,
        builder: (context, _) {
          final collections = store.collectionCounts.entries.toList()
            ..sort((a, b) => b.value.compareTo(a.value));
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
                    trailing: Text('${entry.value}'),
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
