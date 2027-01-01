import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';
import 'package:url_launcher/url_launcher.dart';
import '../../app/ui/pick_components.dart';
import '../../services/reader/reader_progress_store.dart';
import '../../core/utils/clip_format.dart';
import '../../core/utils/share_text.dart';
import '../../data/models/attachment.dart';
import '../../data/models/clip_item.dart';
import '../../data/models/highlight.dart';
import '../../data/sync/attachment_paths.dart';
import '../../services/attachments/attachment_opener.dart';
import '../../services/attachments/attachment_upload_result.dart';
import '../../state/clip_store.dart';
import 'highlight_selection.dart';
import 'reader_layout.dart';
import 'reader_meta.dart';
import 'wikilink_reader.dart';

class ItemDetailPage extends StatefulWidget {
  const ItemDetailPage({
    super.key,
    required this.store,
    required this.itemId,
    this.embedded = false,
    this.progressStore,
    this.onOpenItem,
  });

  final ClipStore store;
  final String itemId;

  /// Persists normalized reader position across app restarts. Tests inject an
  /// in-memory store; production uses SharedPreferences.
  final ReaderProgressStore? progressStore;

  /// When true the page is embedded in the wide three-pane workspace: no
  /// AppBar, the reader toolbar doubles as the top bar. When false (pushed
  /// route) an AppBar with back navigation is shown.
  final bool embedded;

  /// Switches the wide-workspace selection when a reader wikilink is tapped.
  /// Pushed routes leave this null and navigate through the router instead.
  final ValueChanged<String>? onOpenItem;

  @override
  State<ItemDetailPage> createState() => _ItemDetailPageState();
}

class _ItemDetailPageState extends State<ItemDetailPage> {
  ClipItem? _item;
  List<Highlight> _highlights = [];
  List<Attachment> _attachments = [];
  bool _attaching = false;
  String? _openingAttachmentId;
  String? _uploadingAttachmentId;
  bool _loading = true;
  bool _loadFailed = false;
  bool _retryingFailure = false;

  /// Latest selected plain text in the body, used by the context-menu
  /// "高亮选中" action.
  SelectedContent? _selectedContent;

  /// Body/source view flag kept per item id. The toggle state is isolated by
  /// clip so switching entries never carries the previous clip's source-view
  /// state onto another entry; an unseen entry defaults to the body view.
  final Map<String, bool> _sourceViewByItem = {};

  bool get _showSource => _sourceViewByItem[widget.itemId] ?? false;

  set _showSource(bool value) => _sourceViewByItem[widget.itemId] = value;

  /// Scroll controller for the reader body; used to jump to a tapped
  /// highlight's located quote.
  final _scrollController = ScrollController();

  /// Normalized reader position used for the thin progress bar and the
  /// back-to-top action.
  final ValueNotifier<double> _scrollProgress = ValueNotifier<double>(0);

  /// Keys locating the scroll viewport and the rendered body text inside it.
  final _scrollKey = GlobalKey();
  final _bodyKey = GlobalKey();

  Timer? _progressSaveTimer;
  int _restoreToken = 0;
  String? _restoreScheduledItemId;
  bool _progressDirty = false;
  bool _restoringProgress = false;
  late final ReaderProgressStore _defaultProgressStore =
      SharedPreferencesReaderProgressStore();

  ReaderProgressStore? get _progressStore =>
      widget.progressStore ?? _defaultProgressStore;

  @override
  void dispose() {
    _scrollController.removeListener(_updateScrollProgress);
    _progressSaveTimer?.cancel();
    unawaited(_persistProgress());
    _scrollController.dispose();
    _scrollProgress.dispose();
    super.dispose();
  }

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
    _scrollController.addListener(_updateScrollProgress);
    // Prefill from the in-memory cache so a cached item renders immediately
    // without a full-screen spinner; highlights / attachments still load
    // asynchronously below.
    _prefillFromCache();
    _load();
  }

  @override
  void didUpdateWidget(ItemDetailPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    // Wide-list selection can swap the item id while this State is reused;
    // reload the new entry instead of showing the previous one's data.
    if (widget.itemId != oldWidget.itemId) {
      _progressSaveTimer?.cancel();
      unawaited(_persistProgress());
      _restoreToken++;
      _restoreScheduledItemId = null;
      _progressDirty = false;
      _restoringProgress = false;
      _highlights = [];
      _attachments = [];
      _openingAttachmentId = null;
      _uploadingAttachmentId = null;
      _selectedContent = null;
      _scrollProgress.value = 0;
      // The source/body flag is read per item id from [_sourceViewByItem], so
      // it must not be reset here; each entry keeps its own isolated view.
      _prefillFromCache();
      _load();
    }
  }

  /// Finds the cached entry in the store list, if present.
  ClipItem? _cachedItem() {
    for (final e in widget.store.items) {
      if (e.id == widget.itemId) return e;
    }
    return null;
  }

  void _prefillFromCache() {
    final cached = _cachedItem();
    if (cached != null) {
      setState(() {
        _item = cached;
        _loading = false;
        _loadFailed = false;
      });
    }
  }

  Future<void> _load() async {
    final cached = _cachedItem();
    setState(() {
      // Only show the full-screen spinner on the first load with nothing
      // rendered yet; once content is on screen, a refresh or item switch
      // keeps the existing reader visible instead of collapsing the whole
      // page to a spinner.
      _loading = cached == null && _item == null;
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

  Future<void> _retryItemFailure(
    ClipItem item, {
    required bool embedding,
  }) async {
    if (_retryingFailure) return;
    setState(() => _retryingFailure = true);
    final messenger = ScaffoldMessenger.of(context);
    try {
      final retried = embedding
          ? await widget.store.retryEmbeddingForItem(item.id)
          : await widget.store.retryEnrichmentForItem(item.id);
      if (!mounted) return;
      await _load();
      messenger.showSnackBar(
        SnackBar(
          content: Text(retried ? '已重新加入后台队列' : '当前条目没有可重试的失败'),
        ),
      );
    } finally {
      if (mounted) setState(() => _retryingFailure = false);
    }
  }

  Future<void> _dismissItemFailure(
    ClipItem item, {
    required bool embedding,
  }) async {
    if (embedding) {
      await widget.store.dismissEmbeddingFailure(item.id);
    } else {
      await widget.store.dismissEnrichmentFailure(item.id);
    }
    if (!mounted) return;
    await _load();
  }

  void _openLinkedItem(String itemId) {
    if (widget.onOpenItem != null) {
      widget.onOpenItem!(itemId);
      return;
    }
    context.push('/item/$itemId');
  }

  WikilinkReaderModel _wikilinkModel(ClipItem item) =>
      WikilinkReaderModel.fromItem(item, widget.store.items);

  /// Dialog to add a highlight: quote (required), optional context, color.
  /// [initialQuote] / [initialContext] prefill the fields when opened from a
  /// body selection; [initialOccurrence] preserves the selected occurrence
  /// for a repeated quote.
  Future<void> _addHighlight({
    String? initialQuote,
    String? initialContext,
    int? initialOccurrence,
  }) async {
    final quoteController = TextEditingController(text: initialQuote ?? '');
    final contextController =
        TextEditingController(text: initialContext ?? '');
    String color = 'yellow';
    final occurrence = initialOccurrence;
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
                      occurrence: occurrence,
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
  /// and open the highlight dialog prefilled with quote + context. Repeated
  /// quotes record their 1-based occurrence so the saved highlight can later
  /// relocate the same match instead of always the first one.
  Future<void> _highlightSelected() async {
    final content = _item?.content ?? '';
    final selected = _selectedContent?.plainText ?? '';
    final extracted = HighlightSelection.fromSelection(
      content: content,
      selectedText: selected,
    );
    if (extracted == null) return;
    final occurrence = HighlightSelection.occurrenceOf(content, selected);
    await _addHighlight(
      initialQuote: extracted.quote,
      initialContext: extracted.context,
      initialOccurrence: occurrence,
    );
  }

  Future<void> _confirmDeleteHighlight(Highlight h) async {
    final confirmed = await _confirm(
      title: '删除此高亮？',
      content: '删除后该高亮标记将从正文与高亮列表中移除，本地与云端记录会同步生效。',
    );
    if (confirmed != true) return;
    await widget.store.deleteHighlight(h.id);
    await _load();
  }

  void _updateScrollProgress() {
    if (!_scrollController.hasClients) return;
    final position = _scrollController.position;
    final next = ReaderScrollProgress.fraction(
      pixels: position.pixels,
      maxScrollExtent: position.maxScrollExtent,
    );
    // Avoid rebuilding the progress bar for sub-pixel floating point changes.
    if ((next - _scrollProgress.value).abs() < 0.001 && next != 0) return;
    _scrollProgress.value = next;
    if (!_restoringProgress) {
      _progressDirty = true;
      _scheduleProgressSave();
    }
  }

  void _scheduleProgressSave() {
    if (_progressStore == null) return;
    _progressSaveTimer?.cancel();
    _progressSaveTimer = Timer(
      const Duration(milliseconds: 500),
      _persistProgress,
    );
  }

  Future<void> _persistProgress() async {
    final store = _progressStore;
    if (store == null || !_progressDirty) return;
    final fraction = _scrollProgress.value;
    await store.save(
      widget.itemId,
      fraction,
      contentHash: _item?.contentHash,
    );
    _progressDirty = false;
  }

  void _scheduleRestoreIfNeeded() {
    if (_item == null || _restoreScheduledItemId == widget.itemId) return;
    _restoreScheduledItemId = widget.itemId;
    final token = ++_restoreToken;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      unawaited(_restorePersistedProgress(token));
    });
  }

  Future<void> _restorePersistedProgress(int token) async {
    final store = _progressStore;
    if (store == null) return;

    final saved = await store.load(
      widget.itemId,
      contentHash: _item?.contentHash,
    );
    if (!mounted ||
        token != _restoreToken ||
        widget.itemId != _restoreScheduledItemId) {
      return;
    }
    if (saved == null || saved.fraction <= 0) return;

    // The body can take a frame or two to layout. Retry briefly rather than
    // jumping against a zero max scroll extent.
    for (var attempt = 0; attempt < 10; attempt++) {
      if (!mounted ||
          token != _restoreToken ||
          widget.itemId != _restoreScheduledItemId) {
        return;
      }
      if (!_scrollController.hasClients) {
        await WidgetsBinding.instance.endOfFrame;
        continue;
      }

      final position = _scrollController.position;
      if (!position.hasContentDimensions || position.maxScrollExtent <= 0) {
        await WidgetsBinding.instance.endOfFrame;
        continue;
      }

      final target = saved.fraction.clamp(0.0, 1.0).toDouble();
      _restoringProgress = true;
      try {
        _scrollController.jumpTo(target * position.maxScrollExtent);
      } finally {
        _restoringProgress = false;
      }
      _scrollProgress.value = target;
      _progressDirty = false;
      return;
    }
  }

  Future<void> _scrollToTop() async {
    if (!_scrollController.hasClients) return;
    await _scrollController.animateTo(
      0,
      duration: const Duration(milliseconds: 240),
      curve: Curves.easeInOut,
    );
  }

  Widget _buildReaderScrollProgress() {
    return ValueListenableBuilder<double>(
      valueListenable: _scrollProgress,
      builder: (context, progress, _) {
        return SizedBox(
          height: 2,
          child: LinearProgressIndicator(
            value: progress,
            minHeight: 2,
            backgroundColor: AppColors.surfaceLow,
            valueColor: const AlwaysStoppedAnimation<Color>(AppColors.primary),
          ),
        );
      },
    );
  }

  Widget _buildBackToTopButton() {
    return ValueListenableBuilder<double>(
      valueListenable: _scrollProgress,
      builder: (context, progress, _) {
        if (!ReaderScrollProgress.shouldShowBackToTop(progress)) {
          return const SizedBox.shrink();
        }
        return FloatingActionButton.small(
          tooltip: '回到顶部',
          onPressed: _scrollToTop,
          child: const Icon(Icons.arrow_upward),
        );
      },
    );
  }

  /// Scrolls the reader body to the located quote for [highlight]. When the
  /// quote is absent from the body, the source view is active, or layout
  /// information is unavailable, it falls back without forcing a scroll
  /// position.
  Future<void> _scrollToHighlight(Highlight highlight) async {
    final content = _item?.content ?? '';
    final matches = HighlightSelection.locateMatches(content, [
      (
        quote: highlight.quote,
        color: highlight.color,
        occurrence: highlight.occurrence,
      ),
    ]);
    if (matches.isEmpty) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('该引文未在当前正文中定位到')),
      );
      return;
    }
    final match = matches.first;
    // Anchor the jump to the paragraph containing the highlight rather than
    // a raw character fraction over the whole body; fall back to no scroll
    // when the paragraph target cannot be derived.
    final fraction = HighlightSelection.paragraphScrollFraction(content, match);
    final bodyContext = _bodyKey.currentContext;
    final scrollContext = _scrollKey.currentContext;
    if (fraction == null ||
        bodyContext == null ||
        scrollContext == null ||
        !_scrollController.hasClients) {
      return;
    }
    final bodyBox = bodyContext.findRenderObject() as RenderBox?;
    final scrollBox = scrollContext.findRenderObject() as RenderBox?;
    if (bodyBox == null || scrollBox == null || !bodyBox.hasSize) return;

    final bodyTop = bodyBox.localToGlobal(Offset.zero).dy -
        scrollBox.localToGlobal(Offset.zero).dy;
    final bodyHeight = bodyBox.size.height;
    final position = _scrollController.position;
    final target = bodyTop + bodyHeight * fraction - position.viewportDimension / 3;
    final clamped = target.clamp(0.0, position.maxScrollExtent);
    await _scrollController.animateTo(
      clamped,
      duration: const Duration(milliseconds: 240),
      curve: Curves.easeInOut,
    );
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

  Future<void> _confirmDeleteAttachment(Attachment a) async {
    final confirmed = await _confirm(
      title: '删除此附件？',
      content: '删除后该附件记录将从附件列表移除，本地与云端记录会同步生效。',
    );
    if (confirmed != true) return;
    await widget.store.deleteAttachment(a.id);
    await _load();
  }

  Future<void> _openAttachment(Attachment attachment) async {
    if (_openingAttachmentId != null) return;
    setState(() => _openingAttachmentId = attachment.id);
    final opener = AttachmentOpener(
      resolveRemoteUrl: widget.store.resolveAttachmentDownloadUri,
    );
    try {
      final result = await opener.open(attachment);
      if (!mounted || result.isOpened) return;
      final message = switch (result.status) {
        AttachmentOpenStatus.missingLocalFile => '本地附件文件已不存在',
        AttachmentOpenStatus.remoteUrlUnavailable =>
          '暂时无法获取云端附件链接，请稍后重试',
        AttachmentOpenStatus.unsupported => '该附件只有元数据，文件尚未同步到本机',
        AttachmentOpenStatus.launchFailed => '没有可打开此附件的应用',
        AttachmentOpenStatus.opened => '',
      };
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(message)),
      );
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('附件打开失败，请稍后重试')),
      );
    } finally {
      if (mounted) {
        setState(() => _openingAttachmentId = null);
      }
    }
  }

  Future<void> _uploadAttachment(Attachment attachment) async {
    if (_uploadingAttachmentId != null) return;
    final messenger = ScaffoldMessenger.of(context);
    setState(() => _uploadingAttachmentId = attachment.id);
    try {
      final result = await widget.store.retryAttachmentUpload(attachment);
      if (!mounted) return;
      await _load();
      if (!mounted) return;
      final message = switch (result.status) {
        AttachmentUploadStatus.uploaded ||
        AttachmentUploadStatus.alreadyUploaded =>
          '附件已上传到云端',
        AttachmentUploadStatus.missingLocalFile => '本地附件文件已不存在',
        AttachmentUploadStatus.unreadableLocalFile => '无法读取本地附件文件',
        AttachmentUploadStatus.remoteUnavailable => '云端同步当前不可用，请稍后重试',
        AttachmentUploadStatus.noLocalBytes => '该附件没有可上传的本地文件',
        AttachmentUploadStatus.failed => '附件上传失败，将在同步时自动重试',
      };
      messenger.showSnackBar(SnackBar(content: Text(message)));
    } catch (_) {
      if (!mounted) return;
      messenger.showSnackBar(
        const SnackBar(content: Text('附件上传失败，请稍后重试')),
      );
    } finally {
      if (mounted) {
        setState(() => _uploadingAttachmentId = null);
      }
    }
  }

  /// Shared confirmation dialog used by the main item, highlight and
  /// attachment delete actions so the interaction is consistent.
  Future<bool?> _confirm({
    required String title,
    required String content,
  }) {
    return showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(title),
        content: Text(content),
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
                      Text('还没有集合，在下方新建一个',
                          style: AppTextStyles.bodySm.copyWith(color: AppColors.onSurfaceVariant)),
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

  /// Dialog to add a tag; comma-separated input, deduped against existing.
  Future<void> _addTag() async {
    final item = _item;
    if (item == null) return;
    final controller = TextEditingController();
    await showDialog<void>(
      context: context,
      builder: (dialogContext) {
        return AlertDialog(
          title: const Text('添加标签'),
          content: TextField(
            controller: controller,
            autofocus: true,
            decoration: const InputDecoration(
              hintText: '输入标签，多个用逗号分隔',
              border: OutlineInputBorder(),
            ),
            onSubmitted: (_) => _submitTags(dialogContext, item, controller),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: () => _submitTags(dialogContext, item, controller),
              child: const Text('添加'),
            ),
          ],
        );
      },
    );
  }

  Future<void> _submitTags(
    BuildContext dialogContext,
    ClipItem item,
    TextEditingController controller,
  ) async {
    final incoming = controller.text
        .split(RegExp(r'[，,、]'))
        .map((t) => t.trim())
        .where((t) => t.isNotEmpty);
    final merged = <String>{...item.tagIds, ...incoming}.toList();
    await widget.store.setItemTags(item.id, merged);
    if (dialogContext.mounted) Navigator.pop(dialogContext);
    await _load();
  }

  Future<void> _removeTag(String tag) async {
    final item = _item;
    if (item == null) return;
    await widget.store.setItemTags(
      item.id,
      item.tagIds.where((t) => t != tag).toList(),
    );
    await _load();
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
                  Padding(
                    padding: EdgeInsets.symmetric(vertical: 24),
                    child: Text('还没有历史版本，编辑后会自动留存。',
                        style: AppTextStyles.bodySm.copyWith(color: AppColors.onSurfaceVariant)),
                  )
                else
                  for (final rev in revisions)
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      leading: const Icon(Icons.history),
                      title: Text('版本 ${rev.revision}'),
                      subtitle: Text(
                        '${formatClipTime(rev.createdAt)} · ${rev.changedBy ?? '本地'}'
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

  /// Copies the flattened reader body (paragraphs separated by blank lines)
  /// to the system clipboard; title, URL and excerpt stay on the link-copy
  /// path so the two actions do not overlap.
  Future<void> _copyBody(ClipItem target) async {
    final body = ReaderLayout.plainText(target.content ?? '');
    await Clipboard.setData(ClipboardData(text: body));
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('正文已复制')),
    );
  }

  /// Opens the original URL in the system browser; falls back to copying.
  Future<void> _openOriginal(ClipItem target) async {
    final uri = Uri.tryParse(target.url);
    if (uri == null) return;
    try {
      await launchUrl(uri, mode: LaunchMode.externalApplication);
    } catch (_) {
      await Clipboard.setData(ClipboardData(text: target.url));
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('无法打开浏览器，已复制原网址')),
      );
    }
  }

  Future<void> _confirmDelete(ClipItem target) async {
    final confirmed = await _confirm(
      title: '删除此剪藏？',
      content: '删除后该条目将被标记为已删除并从当前列表移除（软删除）；本地与云端记录会同步标记。',
    );
    if (confirmed != true) return;
    await widget.store.delete(target.id);
    if (!mounted) return;
    if (widget.embedded) {
      // Embedded in the workspace: stay on the pane and show the missing state;
      // do not pop the host route.
      await _load();
    } else {
      context.pop();
    }
  }

  /// Opens a dialog to edit the item title; persists via [ClipStore.updateItemMeta].
  Future<void> _editTitle(ClipItem item) async {
    final controller = TextEditingController(text: item.title);
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('编辑标题'),
        content: TextField(
          controller: controller,
          autofocus: true,
          decoration: const InputDecoration(
            hintText: '剪藏标题',
            border: OutlineInputBorder(),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('保存'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    final title = controller.text.trim();
    if (title.isEmpty) return;
    await widget.store.updateItemMeta(item.id, title: title);
    await _load();
  }

  /// Opens a dialog to edit the AI excerpt; an empty input leaves the
  /// existing excerpt untouched rather than overwriting it with blank.
  Future<void> _editExcerpt(ClipItem item) async {
    final controller = TextEditingController(text: item.excerpt ?? '');
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('编辑概要'),
        content: TextField(
          controller: controller,
          autofocus: true,
          maxLines: 5,
          decoration: const InputDecoration(
            hintText: 'AI 概要或手动备注',
            border: OutlineInputBorder(),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('保存'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    final excerpt = controller.text.trim();
    if (excerpt.isEmpty) return;
    await widget.store.updateItemMeta(item.id, excerpt: excerpt);
    await _load();
  }

  /// Highlight intervals located inside the current body text, for back-marking
  /// the rendered article. Quotes absent from the body are ignored here but
  /// still listed in the highlight reference panel below. When the same quote
  /// repeats, the saved [Highlight.occurrence] selects which match to mark.
  List<HighlightMatch> _bodyMatches() {
    return HighlightSelection.locateMatches(
      _item?.content ?? '',
      [
        for (final h in _highlights)
          (quote: h.quote, color: h.color, occurrence: h.occurrence),
      ],
    );
  }

  /// Renders the body as rich text, one paragraph per row with inter-paragraph
  /// spacing. Saved highlight backgrounds are applied to the located
  /// substrings; unmatched quotes are only listed below.
  Widget _buildBodyRich(
    String content,
    WikilinkReaderModel wikilinks,
    Map<String, ClipItem> itemsById,
  ) {
    return WikilinkBodyText(
      content: content,
      highlights: _bodyMatches(),
      model: wikilinks,
      itemsById: itemsById,
      onOpenItem: _openLinkedItem,
    );
  }

  /// Ordered provenance entries for the dedicated reader meta row; kept as a
  /// delegate so the page renders the structured [ReaderMetaEntry] list.
  List<ReaderMetaEntry> _provenanceEntries(ClipItem item) =>
      ReaderMeta.provenanceEntries(item);

  /// Pinned provenance / reading-metadata strip rendered above the scrollable
  /// body. Kept outside the reader [SingleChildScrollView] so the source,
  /// author, date, word count and reading-minute entries stay visible while
  /// the article body scrolls; it mirrors the body's 720px reading column.
  Widget _buildMetaHeader(ClipItem item) {
    final entries = _provenanceEntries(item);
    if (entries.isEmpty) return const SizedBox.shrink();
    return Container(
      padding: const EdgeInsets.fromLTRB(
        AppSpacing.section,
        AppSpacing.sm,
        AppSpacing.section,
        AppSpacing.sm,
      ),
      decoration: const BoxDecoration(
        border: Border(bottom: BorderSide(color: AppColors.outlineVariant)),
      ),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 720),
          child: Wrap(
            spacing: AppSpacing.md,
            runSpacing: AppSpacing.xs,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              for (final entry in entries)
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      entry.icon,
                      size: 13,
                      color: AppColors.onSurfaceVariant,
                    ),
                    const SizedBox(width: AppSpacing.xs),
                    Text(
                      entry.display,
                      style: AppTextStyles.monoSm
                          .copyWith(color: AppColors.onSurfaceVariant),
                    ),
                  ],
                ),
            ],
          ),
        ),
      ),
    );
  }

  /// Delegates to the pure [ReaderMeta.frontmatter] helper so the YAML block
  /// stays unit-testable outside the widget.
  String _frontmatter(ClipItem item) => ReaderMeta.frontmatter(item);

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
              if (!widget.embedded)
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

  /// Stitch reader toolbar: URL + copy on the left, source toggle / open
  /// original on the right; embedded mode also carries history/delete.
  Widget _buildReaderToolbar(ClipItem item) {
    return Container(
      padding: const EdgeInsets.symmetric(
        horizontal: AppSpacing.lg,
        vertical: AppSpacing.sm,
      ),
      decoration: const BoxDecoration(
        border: Border(bottom: BorderSide(color: AppColors.outlineVariant)),
      ),
      child: Row(
        children: [
          const Icon(Icons.link, size: 18, color: AppColors.primary),
          const SizedBox(width: AppSpacing.sm),
          Expanded(
            child: InkWell(
              onTap: () => _openOriginal(item),
              borderRadius: BorderRadius.circular(AppRadius.sm),
              child: Text(
                item.url,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: AppTextStyles.monoSm.copyWith(
                  color: AppColors.primary,
                  decoration: TextDecoration.underline,
                  decorationColor: AppColors.primary,
                ),
              ),
            ),
          ),
          AppIconButton(
            icon: Icons.content_copy,
            tooltip: '复制原网址',
            onPressed: () => _copyLink(item),
          ),
          if (ReaderMeta.hasBodyContent(item)) ...[
            const SizedBox(width: AppSpacing.xs),
            AppIconButton(
              icon: Icons.description_outlined,
              tooltip: '复制正文',
              onPressed: () => _copyBody(item),
            ),
          ],
          const SizedBox(width: AppSpacing.xs),
          _ToolbarButton(
            icon: Icons.code,
            label: _showSource ? '返回正文' : '查看源码',
            onPressed: () => setState(() => _showSource = !_showSource),
          ),
          const SizedBox(width: AppSpacing.sm),
          _ToolbarButton(
            icon: Icons.open_in_new,
            label: '打开原网页',
            onPressed: () => _openOriginal(item),
          ),
          if (widget.embedded) ...[
            const SizedBox(width: AppSpacing.sm),
            AppIconButton(
              icon: Icons.history,
              tooltip: '历史版本',
              onPressed: _showHistory,
            ),
            AppIconButton(
              icon: Icons.delete_outline,
              tooltip: '删除',
              onPressed: () => _confirmDelete(item),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildProcessingFailures(ClipItem item) {
    final cards = <Widget>[];
    if (item.enrichmentFailed) {
      cards.add(_buildFailureCard(
        icon: Icons.auto_awesome_outlined,
        title: 'AI 整理失败',
        detail: item.enrichmentErrorDetail,
        retryLabel: '重试整理',
        onRetry: () => _retryItemFailure(item, embedding: false),
        onDismiss: () => _dismissItemFailure(item, embedding: false),
      ));
    }
    if (item.embeddingErrorDetail.isNotEmpty) {
      cards.add(_buildFailureCard(
        icon: Icons.analytics_outlined,
        title: '向量嵌入失败',
        detail: item.embeddingErrorDetail,
        retryLabel: '重试向量',
        onRetry: () => _retryItemFailure(item, embedding: true),
        onDismiss: () => _dismissItemFailure(item, embedding: true),
      ));
    }
    if (cards.isEmpty) return const SizedBox.shrink();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        ...cards,
        const SizedBox(height: AppSpacing.md),
      ],
    );
  }

  Widget _buildFailureCard({
    required IconData icon,
    required String title,
    required String detail,
    required String retryLabel,
    required VoidCallback onRetry,
    required VoidCallback onDismiss,
  }) {
    final colorScheme = Theme.of(context).colorScheme;
    return Container(
      margin: const EdgeInsets.only(bottom: AppSpacing.sm),
      padding: const EdgeInsets.all(AppSpacing.md),
      decoration: BoxDecoration(
        color: colorScheme.errorContainer,
        borderRadius: BorderRadius.circular(AppRadius.md),
        border: Border.all(
          color: colorScheme.error.withValues(alpha: 0.35),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(icon, size: 18, color: colorScheme.onErrorContainer),
              const SizedBox(width: AppSpacing.xs),
              Expanded(
                child: Text(
                  title,
                  style: AppTextStyles.titleSm.copyWith(
                    color: colorScheme.onErrorContainer,
                  ),
                ),
              ),
            ],
          ),
          if (detail.isNotEmpty) ...[
            const SizedBox(height: AppSpacing.xs),
            Text(
              detail,
              maxLines: 3,
              overflow: TextOverflow.ellipsis,
              style: AppTextStyles.bodySm.copyWith(
                color: colorScheme.onErrorContainer,
              ),
            ),
          ],
          const SizedBox(height: AppSpacing.sm),
          Row(
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              TextButton(
                onPressed: _retryingFailure ? null : onDismiss,
                child: const Text('忽略'),
              ),
              const SizedBox(width: AppSpacing.xs),
              FilledButton.tonal(
                onPressed: _retryingFailure ? null : onRetry,
                child: _retryingFailure
                    ? const SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : Text(retryLabel),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildSummaryCard(ClipItem item) {
    final lines = ReaderMeta.excerptLines(item.excerpt);
    return Container(
      padding: const EdgeInsets.all(AppSpacing.lg),
      decoration: BoxDecoration(
        color: AppColors.surfaceLow,
        borderRadius: BorderRadius.circular(AppRadius.md),
        border: Border.all(color: AppColors.outlineVariant),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Icons.auto_awesome, size: 18, color: AppColors.tertiary),
              const SizedBox(width: AppSpacing.sm),
              Text('AI 自动概要', style: AppTextStyles.titleSm),
              const Spacer(),
              AppIconButton(
                icon: Icons.edit_outlined,
                tooltip: '编辑概要',
                onPressed: () => _editExcerpt(item),
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.sm),
          if (lines.isEmpty)
            Text(
              '保存后由 AI 自动整理概要；点击右上角可手动编辑。',
              style: AppTextStyles.bodyMd.copyWith(
                color: AppColors.onSurfaceVariant,
              ),
            )
          else if (lines.length > 1)
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                for (final line in lines)
                  Padding(
                    padding: const EdgeInsets.only(bottom: AppSpacing.xs),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Padding(
                          padding: EdgeInsets.only(top: 2),
                          child: Text('• ', style: AppTextStyles.bodyMd),
                        ),
                        Expanded(
                          child: Text(
                            line,
                            style: AppTextStyles.bodyMd,
                            softWrap: true,
                          ),
                        ),
                      ],
                    ),
                  ),
              ],
            )
          else
            Text(
              lines.first,
              style: AppTextStyles.bodyMd,
              softWrap: true,
            ),
        ],
      ),
    );
  }

  Widget _buildTagsRow(ClipItem item) {
    return Wrap(
      spacing: AppSpacing.sm,
      runSpacing: AppSpacing.xs,
      children: [
        for (final tag in item.tagIds)
          TagChip(
            label: '#$tag',
            onRemove: () => _removeTag(tag),
          ),
        Material(
          color: AppColors.surfaceLowest,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(AppRadius.sm),
            side: const BorderSide(color: AppColors.outlineVariant),
          ),
          child: InkWell(
            onTap: _addTag,
            borderRadius: BorderRadius.circular(AppRadius.sm),
            child: Padding(
              padding: const EdgeInsets.symmetric(
                horizontal: AppSpacing.md,
                vertical: AppSpacing.xs / 2,
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(Icons.add, size: 15, color: AppColors.primary),
                  const SizedBox(width: AppSpacing.xs),
                  Text('添加标签',
                      style: AppTextStyles.labelMd
                          .copyWith(color: AppColors.primary)),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildSectionHeader(String label, {Widget? trailing}) {
    return Row(
      children: [
        Text(label, style: AppTextStyles.titleSm),
        const Spacer(),
        ?trailing,
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final item = _item;
    final wikilinks = item == null ? null : _wikilinkModel(item);
    final itemsById = {
      for (final entry in widget.store.items) entry.id: entry,
    };
    _scheduleRestoreIfNeeded();
    final hasExcerpt = item?.excerpt?.trim().isNotEmpty ?? false;
    final body = _loading
        ? const Center(child: CircularProgressIndicator())
        : (item == null || _loadFailed)
            ? _buildMissingState()
            : Column(
                children: [
                  _buildReaderToolbar(item),
                  _buildReaderScrollProgress(),
                  _buildMetaHeader(item),
                  Expanded(
                    child: KeyedSubtree(
                      key: _scrollKey,
                      child: SingleChildScrollView(
                        // Per-item PageStorage key so the reader scroll offset
                        // persists and restores when the clip's detail pane or
                        // route is shown again after a switch or back navigation.
                        key: PageStorageKey<String>('reader-scroll-${widget.itemId}'),
                        controller: _scrollController,
                        padding: const EdgeInsets.symmetric(
                          horizontal: AppSpacing.section,
                          vertical: AppSpacing.xl,
                        ),
                      child: Center(
                        child: ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 720),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              _buildProcessingFailures(item),
                              // Category badge row
                              if (item.categoryPath != null &&
                                  item.categoryPath!.isNotEmpty)
                                SourceBadge(
                                  label: '分类：${item.categoryPath}',
                                  icon: Icons.auto_awesome,
                                  tertiary: true,
                                ),
                              const SizedBox(height: AppSpacing.xs),
                              Row(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Expanded(
                                    child: Text(
                                      item.title,
                                      style: AppTextStyles.headlineLg,
                                    ),
                                  ),
                                  AppIconButton(
                                    icon: Icons.edit_outlined,
                                    tooltip: '编辑标题',
                                    onPressed: () => _editTitle(item),
                                  ),
                                ],
                              ),
                              const SizedBox(height: AppSpacing.md),
                              _buildTagsRow(item),
                              const SizedBox(height: AppSpacing.xl),
                              _buildSummaryCard(item),
                              if (hasExcerpt)
                                const SizedBox(height: AppSpacing.xl),
                              // Article body / raw source
                              if (_showSource)
                                Container(
                                  width: double.infinity,
                                  padding: const EdgeInsets.all(AppSpacing.lg),
                                  decoration: BoxDecoration(
                                    color: AppColors.surfaceLow,
                                    borderRadius:
                                        BorderRadius.circular(AppRadius.md),
                                    border: Border.all(
                                        color: AppColors.outlineVariant),
                                  ),
                                  child: SelectableText(
                                    item.content ?? '',
                                    style: AppTextStyles.monoMd,
                                  ),
                                )
                              else
                                SelectionArea(
                                  onSelectionChanged: (content) {
                                    _selectedContent = content;
                                  },
                                  contextMenuBuilder:
                                      (context, selectableRegionState) {
                                    final items = List<ContextMenuButtonItem>.from(
                                        selectableRegionState
                                            .contextMenuButtonItems);
                                    items.add(ContextMenuButtonItem(
                                      label: '高亮选中',
                                      onPressed: () {
                                        selectableRegionState.hideToolbar();
                                        _highlightSelected();
                                      },
                                    ));
                                    return AdaptiveTextSelectionToolbar.buttonItems(
                                      anchors: selectableRegionState
                                          .contextMenuAnchors,
                                      buttonItems: items,
                                    );
                                  },
                                  child: KeyedSubtree(
                                    key: _bodyKey,
                                    child: ReaderMeta.hasBodyContent(item)
                                        ? _buildBodyRich(
                                            item.content ?? '',
                                            wikilinks ??
                                                const WikilinkReaderModel(
                                                    links: []),
                                            itemsById,
                                          )
                                        : Text(
                                            '暂无正文内容。',
                                            style: AppTextStyles.bodyLg
                                                .copyWith(
                                              color: AppColors.onSurfaceVariant,
                                            ),
                                          ),
                                  ),
                                ),
                              if (wikilinks != null && !wikilinks.isEmpty) ...[
                                const SizedBox(height: AppSpacing.xl),
                                WikilinkRelatedNotes(
                                  model: wikilinks,
                                  itemsById: itemsById,
                                  onOpenItem: _openLinkedItem,
                                ),
                              ],
                              const SizedBox(height: AppSpacing.xl),
                              // Frontmatter block
                              Container(
                                width: double.infinity,
                                padding: const EdgeInsets.all(AppSpacing.lg),
                                decoration: BoxDecoration(
                                  color: AppColors.surfaceLow,
                                  borderRadius:
                                      BorderRadius.circular(AppRadius.md),
                                  border: Border.all(
                                      color: AppColors.outlineVariant),
                                ),
                                child: SelectableText(
                                  _frontmatter(item),
                                  style: AppTextStyles.monoMd,
                                ),
                              ),
                              const SizedBox(height: AppSpacing.section),
                              // Collections
                              _buildSectionHeader(
                                '集合',
                                trailing: TextButton.icon(
                                  onPressed: _editCollections,
                                  icon: const Icon(Icons.edit_outlined, size: 18),
                                  label: const Text('编辑'),
                                ),
                              ),
                              const SizedBox(height: AppSpacing.sm),
                              if (item.collectionIds.isNotEmpty)
                                Wrap(
                                  spacing: AppSpacing.sm,
                                  runSpacing: AppSpacing.xs,
                                  children: item.collectionIds
                                      .map((c) => TagChip(
                                            label: c,
                                            active: true,
                                          ))
                                      .toList(),
                                )
                              else
                                Text('还没有加入集合',
                                    style: AppTextStyles.bodySm.copyWith(color: AppColors.onSurfaceVariant)),
                              const SizedBox(height: AppSpacing.section),
                              // Highlights
                              _buildSectionHeader(
                                '高亮',
                                trailing: TextButton.icon(
                                  onPressed: _addHighlight,
                                  icon: const Icon(Icons.format_quote, size: 18),
                                  label: const Text('添加'),
                                ),
                              ),
                              const SizedBox(height: AppSpacing.sm),
                              if (_highlights.isEmpty)
                                Text(
                                    '还没有高亮：在正文中长按选中文字，点「高亮选中」即可，也可手动粘贴原文添加。',
                                    style: AppTextStyles.bodySm.copyWith(color: AppColors.onSurfaceVariant))
                              else
                                for (final h in _highlights)
                                  Container(
                                    margin: const EdgeInsets.only(
                                        bottom: AppSpacing.sm),
                                    padding: const EdgeInsets.all(AppSpacing.lg),
                                    decoration: BoxDecoration(
                                      color: _colors[h.color] ??
                                          _colors['yellow'],
                                      borderRadius:
                                          BorderRadius.circular(AppRadius.md),
                                    ),
                                    child: Row(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Expanded(
                                          child: InkWell(
                                            onTap: () =>
                                                _scrollToHighlight(h),
                                            borderRadius: BorderRadius.circular(
                                                AppRadius.md),
                                            child: Column(
                                              crossAxisAlignment:
                                                  CrossAxisAlignment.start,
                                              children: [
                                                Text(h.quote,
                                                    style: const TextStyle(
                                                        fontStyle:
                                                            FontStyle.italic)),
                                                if (h.context != null &&
                                                    h.context!.isNotEmpty)
                                                  Padding(
                                                    padding:
                                                        const EdgeInsets.only(
                                                            top: AppSpacing.xs),
                                                    child: Text(
                                                      h.context!,
                                                      style: const TextStyle(
                                                          fontSize: 12,
                                                          color: AppColors.onSurfaceVariant),
                                                    ),
                                                  ),
                                              ],
                                            ),
                                          ),
                                        ),
                                        IconButton(
                                          icon: const Icon(Icons.close, size: 18),
                                          tooltip: '删除高亮',
                                          onPressed: () =>
                                              _confirmDeleteHighlight(h),
                                        ),
                                      ],
                                    ),
                                  ),
                              const SizedBox(height: AppSpacing.section),
                              // Attachments
                              _buildSectionHeader(
                                '附件',
                                trailing: TextButton.icon(
                                  onPressed:
                                      _attaching ? null : _pickAttachment,
                                  icon: _attaching
                                      ? const SizedBox(
                                          width: 16,
                                          height: 16,
                                          child: CircularProgressIndicator(
                                              strokeWidth: 2),
                                        )
                                      : const Icon(Icons.attach_file, size: 18),
                                  label: const Text('添加'),
                                ),
                              ),
                              const SizedBox(height: AppSpacing.sm),
                              if (_attachments.isEmpty)
                                Text('还没有附件，可添加截图、图片或文件。',
                                    style: AppTextStyles.bodySm.copyWith(color: AppColors.onSurfaceVariant))
                              else
                                for (final a in _attachments)
                                  ListTile(
                                    contentPadding: EdgeInsets.zero,
                                    onTap: () => _openAttachment(a),
                                    leading: Icon(
                                      a.kind == 'image'
                                          ? Icons.image_outlined
                                          : Icons.insert_drive_file_outlined,
                                    ),
                                    title: Text(a.fileName ?? '未命名文件',
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis),
                                    subtitle: Text([
                                      if (a.mimeType != null &&
                                          a.mimeType!.isNotEmpty)
                                        a.mimeType!,
                                      if (a.sizeBytes != null)
                                        AttachmentPaths.formatSize(a.sizeBytes),
                                      if (a.hasLocalFile)
                                        '本机文件'
                                      else if (a.isUploaded)
                                        '云端附件'
                                      else
                                        '等待文件同步',
                                    ].join(' · ')),
                                    trailing: Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        if (_openingAttachmentId == a.id ||
                                            _uploadingAttachmentId == a.id)
                                          const Padding(
                                            padding: EdgeInsets.all(12),
                                            child: SizedBox(
                                              width: 18,
                                              height: 18,
                                              child: CircularProgressIndicator(
                                                  strokeWidth: 2),
                                            ),
                                          )
                                        else ...[
                                          if (a.hasLocalFile &&
                                              widget.store.isSignedIn)
                                            IconButton(
                                              icon: const Icon(
                                                Icons.cloud_upload_outlined,
                                                size: 18,
                                              ),
                                              tooltip: '上传到云端',
                                              onPressed: () =>
                                                  _uploadAttachment(a),
                                            ),
                                          IconButton(
                                            icon: const Icon(
                                              Icons.open_in_new,
                                              size: 18,
                                            ),
                                            tooltip: '打开附件',
                                            onPressed: () => _openAttachment(a),
                                          ),
                                        ],
                                        IconButton(
                                          icon: const Icon(Icons.close, size: 18),
                                          tooltip: '删除附件',
                                          onPressed: () =>
                                              _confirmDeleteAttachment(a),
                                        ),
                                      ],
                                    ),
                                  ),
                            ],
                          ),
                        ),
                      ),
                      ),
                    ),
                  ),
                ],
              );

    final backToTop = _buildBackToTopButton();
    if (widget.embedded) {
      return Scaffold(body: body, floatingActionButton: backToTop);
    }
    return Scaffold(
      appBar: AppBar(
        title: const Text('详情'),
        actions: [
          IconButton(
            tooltip: '历史版本',
            onPressed: _showHistory,
            icon: const Icon(Icons.history),
          ),
          IconButton(
            tooltip: '删除',
            onPressed: () => _confirmDelete(item!),
            icon: const Icon(Icons.delete_outline),
          ),
        ],
      ),
      body: body,
      floatingActionButton: backToTop,
    );
  }
}

/// Compact toolbar button used in the reader toolbar (Stitch surface chip).
class _ToolbarButton extends StatelessWidget {
  const _ToolbarButton({
    required this.icon,
    required this.label,
    required this.onPressed,
  });

  final IconData icon;
  final String label;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: AppColors.surfaceContainer,
      borderRadius: BorderRadius.circular(AppRadius.md),
      child: InkWell(
        onTap: onPressed,
        borderRadius: BorderRadius.circular(AppRadius.md),
        child: Padding(
          padding: const EdgeInsets.symmetric(
            horizontal: AppSpacing.md,
            vertical: AppSpacing.xs + 2,
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 16, color: AppColors.onSurface),
              const SizedBox(width: AppSpacing.xs),
              Text(label, style: AppTextStyles.labelMd),
            ],
          ),
        ),
      ),
    );
  }
}
