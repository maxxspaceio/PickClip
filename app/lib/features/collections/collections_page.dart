import 'package:flutter/material.dart';
import '../../state/clip_store.dart';

class CollectionsPage extends StatelessWidget {
  const CollectionsPage({super.key, required this.store});

  final ClipStore store;

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: store,
      builder: (context, _) {
        final paths = store.categoryPaths;
        if (paths.isEmpty) {
          return const Center(child: Text('暂无集合分类'));
        }
        return ListView.separated(
          itemCount: paths.length,
          itemBuilder: (context, i) => ListTile(
            leading: const Icon(Icons.folder_outlined),
            title: Text(paths[i]),
          ),
          separatorBuilder: (_, __) => const Divider(height: 1),
        );
      },
    );
  }
}
