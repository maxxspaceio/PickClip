import 'package:material_ui/material_ui.dart';
import 'package:go_router/go_router.dart';

import '../../app/theme.dart';
import '../../state/clip_store.dart';
import '../labels/label_filter.dart';

class TagsPage extends StatefulWidget {
  const TagsPage({super.key, required this.store, this.onApplied});

  final ClipStore store;

  /// Called after a tag filter is applied when the page is embedded in the
  /// home content pane; null (standalone routed screen) falls back to popping
  /// the route.
  final VoidCallback? onApplied;

  /// Keeps labels whose name matches the trimmed query case-insensitively.
  /// Every whitespace-separated query token must appear as a substring; an
  /// empty query returns the input unchanged. Exposed for unit testing
  /// alongside the page's list rendering.
  static Map<String, int> filterByName(Map<String, int> counts, String query) =>
      filterLabelCounts(counts, query);

  @override
  State<TagsPage> createState() => _TagsPageState();
}

class _TagsPageState extends State<TagsPage> {
  final _controller = TextEditingController();
  String _query = '';

  ClipStore get store => widget.store;

  /// Embedded pages render directly inside the home content pane and must not
  /// wrap themselves in another [Scaffold] / [AppBar]; standalone routed
  /// screens keep their own scaffold chrome.
  bool get _embedded => widget.onApplied != null;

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
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Widget _buildBody(BuildContext context) {
    return AnimatedBuilder(
      animation: store,
      builder: (context, _) {
        final entries = sortLabelCounts(
          TagsPage.filterByName(store.tagCounts, _query).entries,
        );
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
                    Text('标签', style: AppTextStyles.titleMd),
                    const SizedBox(width: AppSpacing.sm),
                    Text(
                      '${entries.length}',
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
                  hintText: '搜索标签名称...',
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
              child: entries.isEmpty
                  ? Center(
                      child: Text(
                        '无匹配标签',
                        style: AppTextStyles.bodySm.copyWith(
                          color: AppColors.onSurfaceVariant,
                        ),
                      ),
                    )
                  : ListView.separated(
                      itemCount: entries.length,
                      itemBuilder: (context, i) {
                        final entry = entries[i];
                        final active = store.activeTag == entry.key;
                        return ListTile(
                          selected: active,
                          selectedTileColor: AppColors.surfaceLow,
                          leading: Icon(
                            Icons.label_outline,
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
                            final applied = widget.onApplied;
                            if (applied != null) {
                              applied();
                            } else {
                              context.pop();
                            }
                          },
                        );
                      },
                      separatorBuilder: (_, _) => const Divider(height: 1),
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
      appBar: AppBar(title: const Text('标签')),
      body: body,
    );
  }
}
