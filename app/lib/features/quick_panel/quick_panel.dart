import 'package:material_ui/material_ui.dart';
import '../../app/theme.dart';
import '../../data/models/clip_item.dart';
import '../../state/clip_store.dart';

/// Floating quick-capture command panel: a minimal URL entry that runs the
/// existing capture + AI organize pipeline, shows the resulting AI preview,
/// and lists recent clips for one-tap navigation.
///
/// Opened via [showQuickPanel]; the panel itself does not own routing — item
/// navigation goes through [onOpenItem] so the host screen can close the
/// dialog and push the detail route.
class QuickPanel extends StatefulWidget {
  const QuickPanel({super.key, required this.store, this.onOpenItem});

  final ClipStore store;
  final ValueChanged<String>? onOpenItem;

  /// Shows the panel as a modal dialog. Closing the dialog before navigation
  /// leaves the host screen untouched.
  static Future<void> show(
    BuildContext context,
    ClipStore store, {
    ValueChanged<String>? onOpenItem,
  }) async {
    await showDialog<void>(
      context: context,
      barrierDismissible: true,
      builder: (_) => QuickPanel(store: store, onOpenItem: onOpenItem),
    );
  }

  @override
  State<QuickPanel> createState() => _QuickPanelState();
}

class _QuickPanelState extends State<QuickPanel> {
  final _urlController = TextEditingController();
  ClipItem? _captured;
  bool _busy = false;
  String? _error;

  ClipStore get store => widget.store;

  @override
  void dispose() {
    _urlController.dispose();
    super.dispose();
  }

  Future<void> _capture() async {
    final url = _urlController.text.trim();
    if (url.isEmpty) {
      setState(() => _error = '请粘贴要剪藏的链接');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
      _captured = null;
    });
    try {
      // Signed-in clips sync to the remote; offline / local-only captures
      // persist on device only.
      final item = await store.capture(
        url: url,
        localOnly: !store.isSignedIn,
      );
      if (!mounted) return;
      setState(() => _captured = item);
    } catch (e) {
      if (!mounted) return;
      setState(() => _error = '剪藏失败：$e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _openItem(String id) {
    Navigator.of(context).pop();
    widget.onOpenItem?.call(id);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final recent = store.items.take(8).toList();
    return Dialog(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 560, maxHeight: 520),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 16, 8, 8),
              child: Row(
                children: [
                  const Icon(Icons.bolt_outlined),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text('快捷剪藏', style: theme.textTheme.titleMedium),
                  ),
                  IconButton(
                    tooltip: '关闭',
                    onPressed: () => Navigator.of(context).pop(),
                    icon: const Icon(Icons.close),
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 20),
              child: TextField(
                controller: _urlController,
                autofocus: true,
                decoration: const InputDecoration(
                  hintText: '粘贴链接，快速收录到知识库',
                  prefixIcon: Icon(Icons.link_outlined),
                ),
                keyboardType: TextInputType.url,
                onSubmitted: (_) => _capture(),
              ),
            ),
            if (_error != null)
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 8, 20, 0),
                child: Text(
                  _error!,
                  style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.error),
                ),
              ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 12, 20, 4),
              child: Row(
                children: [
                  FilledButton.icon(
                    onPressed: _busy ? null : _capture,
                    icon: _busy
                        ? const SizedBox(
                            width: 16,
                            height: 16,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.check),
                    label: Text(
                      store.isSignedIn ? '保存并同步' : '仅保存到本地',
                    ),
                  ),
                ],
              ),
            ),
            if (_captured != null) _PreviewCard(item: _captured!),
            const Divider(height: 24),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
              child: Text('最近剪藏', style: theme.textTheme.titleSmall),
            ),
            Expanded(
              child: recent.isEmpty
                  ? Center(
                      child: Text('暂无最近剪藏', style: AppTextStyles.bodySm.copyWith(color: AppColors.onSurfaceVariant)),
                    )
                  : ListView(
                      shrinkWrap: true,
                      children: [
                        for (final item in recent)
                          ListTile(
                            dense: true,
                            leading: const Icon(Icons.article_outlined, size: 18),
                            title: Text(
                              item.title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                            subtitle: Text(
                              ClipStore.sourceLabel(item),
                              style: theme.textTheme.bodySmall,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                            onTap: () => _openItem(item.id),
                          ),
                      ],
                    ),
            ),
          ],
        ),
      ),
    );
  }
}

/// AI organize result preview for the just-captured item.
class _PreviewCard extends StatelessWidget {
  const _PreviewCard({required this.item});

  final ClipItem item;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final excerpt = item.excerpt?.trim() ?? '';
    return Container(
      margin: const EdgeInsets.fromLTRB(20, 12, 20, 0),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: theme.colorScheme.surfaceContainerLow,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Icons.auto_awesome_outlined, size: 18),
              const SizedBox(width: 8),
              Text('AI 处理结果', style: theme.textTheme.titleSmall),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            excerpt.isEmpty ? '整理中，摘要稍后生成…' : excerpt,
            style: theme.textTheme.bodyMedium?.copyWith(
              color: excerpt.isEmpty
                  ? theme.colorScheme.onSurfaceVariant
                  : null,
            ),
            maxLines: 3,
            overflow: TextOverflow.ellipsis,
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              if (item.categoryPath != null && item.categoryPath!.isNotEmpty)
                Chip(
                  avatar: const Icon(Icons.folder_outlined, size: 16),
                  label: Text(item.categoryPath!),
                  padding: EdgeInsets.zero,
                ),
              for (final tag in item.tagIds)
                Chip(label: Text(tag), padding: EdgeInsets.zero),
            ],
          ),
        ],
      ),
    );
  }
}
