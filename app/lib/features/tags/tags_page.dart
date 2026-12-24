import 'package:material_ui/material_ui.dart';
import 'package:go_router/go_router.dart';
import '../../state/clip_store.dart';

class TagsPage extends StatelessWidget {
  const TagsPage({super.key, required this.store});

  final ClipStore store;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('标签')),
      body: AnimatedBuilder(
        animation: store,
        builder: (context, _) {
          final entries = store.tagCounts.entries.toList()
            ..sort((a, b) => b.value.compareTo(a.value));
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
                trailing: Text('${entry.value}'),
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
