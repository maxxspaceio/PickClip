import 'package:material_ui/material_ui.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';
import '../../core/utils/share_text.dart';
import '../../data/models/attachment.dart';
import '../../data/models/clip_item.dart';
import '../../data/models/highlight.dart';
import '../../data/sync/attachment_paths.dart';
import '../../state/clip_store.dart';
import 'highlight_selection.dart';

class ItemDetailPage extends StatefulWidget {
  const ItemDetailPage({super.key, required this.store, required this.itemId});

  final ClipStore store;
  final String itemId;

  @override
  State<ItemDetailPage> createState() => _ItemDetailPageState();
}

class _ItemDetailPageState extends State<ItemDetailPage> {
  ClipItem? _item;
  List<Highlight> _highlights = [];
  List<Attachment> _attachments = [];
  bool _attaching = false;
  bool _loading = true;
  bool _loadFailed = false;

  /// Latest selected plain text in the body, used by the context-menu
  /// "高亮选中" action.
  SelectedContent? _selectedContent;

  /// Highlight color swatches offered in the add dialog.
  static const _colors = {
    'yellow': Color(0xFFFFF3CD),
    'blue': Color(0xFFD6EAF8),
    'green': Color(0xFFD5F5E3),
    'pink': Color(0xFFFADBD8),
  };

  static const _colorLabels = {
    'yellow': '黄色',
    'blue': '蓝色',
    'green': '绿色',
    'pink': '粉色',
  };

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _loadFailed = false;
    });
    try {
      final item = await widget.store.getById(widget.itemId);
      final highlights = await widget.store.listHighlights(widget.itemId);
      final attachments = await widget.store.listAttachments(widget.itemId);
      if (!mounted) return;
      setState(() {
        _item = item;
        _highlights = highlights;
        _attachments = attachments;
        _loading = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _loadFailed = true;
        _loading = false;
      });
    }
  }

  /// Dialog to add a highlight: quote (required), optional context, color.
  /// [initialQuote] / [initialContext] prefill the fields when the dialog is
  /// opened from a body selection.
  Future<void> _addHighlight({
    String? initialQuote,
    String? initialContext,
  }) async {
    final quoteController = TextEditingController(text: initialQuote ?? '');
    final contextController =
        TextEditingController(text: initialContext ?? '');
    String color = 'yellow';
    await showDialog<void>(
      context: context,
      builder: (dialogContext) {
        return StatefulBuilder(
          builder: (dialogContext, setDialog) {
            return AlertDialog(
              title: const Text('添加高亮'),
              content: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    TextField(
                      controller: quoteController,
                      maxLines: 4,
                      decoration: const InputDecoration(
                        hintText: '粘贴或输入要高亮的原文',
                        border: OutlineInputBorder(),
                      ),
                    ),
                    const SizedBox(height: 12),
                    TextField(
                      controller: contextController,
                      maxLines: 2,
                      decoration: const InputDecoration(
                        hintText: '上下文（可选）',
                        border: OutlineInputBorder(),
                      ),
                    ),
                    const SizedBox(height: 12),
                    const Text('颜色'),
                    const SizedBox(height: 4),
                    Wrap(
                      spacing: 8,
                      children: [
                        for (final entry in _colors.entries)
                          ChoiceChip(
                            label: Text(_colorLabels[entry.key] ?? entry.key),
                            selected: color == entry.key,
                            onSelected: (_) =>
                                setDialog(() => color = entry.key),
                          ),
                      ],
                    ),
                  ],
                ),
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(dialogContext),
                  child: const Text('取消'),
                ),
                FilledButton(
                  onPressed: () async {
                    final quote = quoteController.text.trim();
                    if (quote.isEmpty) return;
                    await widget.store.addHighlight(
                      itemId: widget.itemId,
                      quote: quote,
                      context: contextController.text.trim(),
                      color: color,
                    );
                    if (dialogContext.mounted) Navigator.pop(dialogContext);
                    await _load();
                  },
                  child: const Text('保存'),
                ),
              ],
            );
          },
        );
      },
    );
  }

  /// Called from the body selection context menu: extract the selected text
  /// and open the highlight dialog prefilled with quote + context.
  Future<void> _highlightSelected() async {
    final content = _item?.content ?? '';
    final selected = _selectedContent?.plainText ?? '';
    final extracted = HighlightSelection.fromSelection(
      content: content,
      selectedText: selected,
    );
    if (extracted == null) return;
    await _addHighlight(
      initialQuote: extracted.quote,
      initialContext: extracted.context,
    );
  }

  Future<void> _deleteHighlight(Highlight h) async {
    await widget.store.deleteHighlight(h.id);
    await _load();
  }

  Future<void> _pickAttachment() async {
    setState(() => _attaching = true);
    try {
      final a = await widget.store.pickAndAttach(widget.itemId);
      if (a != null) await _load();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('附件添加失败：$e')),
        );
      }
    } finally {
      if (mounted) setState(() => _attaching = false);
    }
  }

  Future<void> _deleteAttachment(Attachment a) async {
    await widget.store.deleteAttachment(a.id);
    await _load();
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

  /// Copies title, URL and excerpt to the system clipboard.
  Future<void> _copyLink(ClipItem target) async {
    await Clipboard.setData(ClipboardData(text: ShareText.forItem(target)));
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('链接与摘要已复制')),
    );
  }

  Future<void> _confirmDelete(ClipItem target) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('删除此剪藏？'),
        content: const Text('删除后将从本机与云端库中移除，此操作不可撤销。'),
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
    await widget.store.delete(target.id);
    if (!mounted) return;
    context.pop();
  }

  Widget _buildMissingState() {
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            Icons.inbox_outlined,
            size: 48,
            color: Theme.of(context).colorScheme.outline,
          ),
          const SizedBox(height: 12),
          Text(_loadFailed ? '加载失败，请稍后重试' : '内容不存在或已被删除'),
          const SizedBox(height: 16),
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              TextButton(
                onPressed: () => context.pop(),
                child: const Text('返回'),
              ),
              if (_loadFailed) ...[
                const SizedBox(width: 8),
                FilledButton(onPressed: _load, child: const Text('重试')),
              ],
            ],
          ),
        ],
      ),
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
              tooltip: '复制链接',
              onPressed: () => _copyLink(item),
              icon: const Icon(Icons.copy_all_outlined),
            ),
          if (item != null)
            IconButton(
              tooltip: '历史版本',
              onPressed: _showHistory,
              icon: const Icon(Icons.history),
            ),
          if (item != null)
            IconButton(
              tooltip: '删除',
              onPressed: () => _confirmDelete(item),
              icon: const Icon(Icons.delete_outline),
            ),
        ],
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : (item == null || _loadFailed)
              ? _buildMissingState()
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
                  SelectionArea(
                    onSelectionChanged: (content) {
                      _selectedContent = content;
                    },
                    contextMenuBuilder: (context, selectableRegionState) {
                      final items = List<ContextMenuButtonItem>.from(
                          selectableRegionState.contextMenuButtonItems);
                      items.add(ContextMenuButtonItem(
                        label: '高亮选中',
                        onPressed: () {
                          selectableRegionState.hideToolbar();
                          _highlightSelected();
                        },
                      ));
                      return AdaptiveTextSelectionToolbar.buttonItems(
                        anchors: selectableRegionState.contextMenuAnchors,
                        buttonItems: items,
                      );
                    },
                    child: Text(item.content!),
                  ),
                ],
                const SizedBox(height: 16),
                Row(
                  children: [
                    const Text('高亮',
                        style: TextStyle(fontWeight: FontWeight.w600)),
                    const Spacer(),
                    TextButton.icon(
                      onPressed: _addHighlight,
                      icon: const Icon(Icons.format_quote, size: 18),
                      label: const Text('添加'),
                    ),
                  ],
                ),
                if (_highlights.isEmpty)
                  const Text('还没有高亮：在正文中长按选中文字，点「高亮选中」即可，也可手动粘贴原文添加。',
                      style: TextStyle(color: Colors.grey))
                else
                  for (final h in _highlights)
                    Container(
                      margin: const EdgeInsets.only(bottom: 8),
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: _colors[h.color] ?? _colors['yellow'],
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(h.quote,
                                    style: const TextStyle(
                                        fontStyle: FontStyle.italic)),
                                if (h.context != null &&
                                    h.context!.isNotEmpty)
                                  Padding(
                                    padding: const EdgeInsets.only(top: 4),
                                    child: Text(
                                      h.context!,
                                      style: const TextStyle(
                                          fontSize: 12, color: Colors.grey),
                                    ),
                                  ),
                              ],
                            ),
                          ),
                          IconButton(
                            icon: const Icon(Icons.close, size: 18),
                            tooltip: '删除高亮',
                            onPressed: () => _deleteHighlight(h),
                          ),
                        ],
                      ),
                    ),
                const SizedBox(height: 16),
                Row(
                  children: [
                    const Text('附件',
                        style: TextStyle(fontWeight: FontWeight.w600)),
                    const Spacer(),
                    TextButton.icon(
                      onPressed: _attaching ? null : _pickAttachment,
                      icon: _attaching
                          ? const SizedBox(
                              width: 16,
                              height: 16,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : const Icon(Icons.attach_file, size: 18),
                      label: const Text('添加'),
                    ),
                  ],
                ),
                if (_attachments.isEmpty)
                  const Text('还没有附件，可添加截图、图片或文件。',
                      style: TextStyle(color: Colors.grey))
                else
                  for (final a in _attachments)
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      leading: Icon(
                        a.kind == 'image'
                            ? Icons.image_outlined
                            : Icons.insert_drive_file_outlined,
                      ),
                      title: Text(a.fileName ?? '未命名文件',
                          maxLines: 1, overflow: TextOverflow.ellipsis),
                      subtitle: Text([
                        if (a.mimeType != null && a.mimeType!.isNotEmpty)
                          a.mimeType!,
                        if (a.sizeBytes != null)
                          AttachmentPaths.formatSize(a.sizeBytes),
                        if (!a.isUploaded) '本地未上传',
                      ].join(' · ')),
                      trailing: IconButton(
                        icon: const Icon(Icons.close, size: 18),
                        tooltip: '删除附件',
                        onPressed: () => _deleteAttachment(a),
                      ),
                    ),
              ],
            ),
    );
  }
}
