import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';

import '../../app/ui/pick_components.dart';
import '../../core/utils/url_normalizer.dart';
import '../../services/link_preview/link_metadata.dart';
import '../../state/clip_store.dart';

/// Floating quick-clipper panel aligned with `docs/stitch_ui/_2/code.html`.
///
/// The AI summary / category are produced after the item is captured, so this
/// screen only shows a placeholder before save; tags entered here are attached
/// to the new item once the capture succeeds. Local-only and synced captures
/// use two distinct [ClipStore.capture] paths.
class CapturePage extends StatefulWidget {
  const CapturePage({super.key, required this.store});

  final ClipStore store;

  @override
  State<CapturePage> createState() => _CapturePageState();
}

class _CapturePageState extends State<CapturePage> {
  final _url = TextEditingController();
  final _title = TextEditingController();
  final _content = TextEditingController();
  final _site = TextEditingController();
  bool _saving = false;
  bool _parsing = false;
  bool _showSource = false;
  String? _urlError;
  String? _status;
  LinkMetadata? _preview;
  String? _previewedUrl;

  /// Tags entered on this screen, attached to the item after capture.
  List<String> _pendingTags = [];

  @override
  void initState() {
    super.initState();
    final pending = widget.store.consumePendingShare();
    if (pending != null) {
      _url.text = pending.url;
      if (pending.title != null) _title.text = pending.title!;
      if (pending.text != null) _content.text = pending.text!;
    }
  }

  @override
  void dispose() {
    _url.dispose();
    _title.dispose();
    _content.dispose();
    _site.dispose();
    super.dispose();
  }

  void _onUrlChanged() {
    setState(() {
      _urlError = null;
      // A manual edit after a successful preview invalidates the cached
      // metadata; the saved clip must not attach another page's author/date.
      if (_previewedUrl != null && _url.text.trim() != _previewedUrl) {
        _preview = null;
        _previewedUrl = null;
      }
    });
  }

  Future<void> _autoPreview() async {
    final url = UrlNormalizer.validateUrl(_url.text.trim());
    if (url == null) {
      setState(() => _urlError = '请输入有效的网址，如 https://example.com/article');
      return;
    }
    setState(() {
      _urlError = null;
      _status = null;
      _parsing = true;
    });
    final meta = await widget.store.previewLink(url);
    if (!mounted) return;
    setState(() {
      _parsing = false;
      _preview = meta;
      _previewedUrl = meta == null ? null : url;
      if (meta == null) {
        _status = '未能抓取页面内容，可手动填写标题与正文';
        return;
      }
      if (_title.text.trim().isEmpty && meta.title.isNotEmpty) {
        _title.text = meta.title;
      }
      if (_site.text.trim().isEmpty && (meta.siteName ?? '').isNotEmpty) {
        _site.text = meta.siteName!;
      }
      if (_content.text.trim().isEmpty && meta.hasContent) {
        _content.text = meta.content!;
      }
      _status = '已解析页面信息，可继续修改';
    });
  }

  /// Splits the captured body into blank-line separated paragraphs for the
  /// readable preview; whitespace-only paragraphs are dropped.
  List<String> _paragraphs() {
    final body = _content.text.trim();
    if (body.isEmpty) return const [];
    return body
        .split(RegExp(r'\n\s*\n'))
        .map((p) => p.trim())
        .where((p) => p.isNotEmpty)
        .toList();
  }

  Future<void> _save({required bool localOnly}) async {
    final url = UrlNormalizer.validateUrl(_url.text.trim());
    if (url == null) {
      setState(() => _urlError = '请输入有效的网址，如 https://example.com/article');
      return;
    }
    setState(() {
      _urlError = null;
      _status = null;
      _saving = true;
    });
    final meta = _preview;
    final newItem = await widget.store.capture(
      url: url,
      title: _title.text.trim().isEmpty ? null : _title.text.trim(),
      content: _content.text.trim().isEmpty ? null : _content.text.trim(),
      siteName: _site.text.trim().isEmpty ? null : _site.text.trim(),
      author: meta?.author,
      publishedAt: meta?.publishedAt,
      siteFavicon: meta?.favicon,
      platform: meta?.platform,
      wordCount: meta?.wordCount,
      readingMinutes: meta?.readingMinutes,
      localOnly: localOnly,
    );
    // Attach pending tags only after the item exists in the store.
    if (_pendingTags.isNotEmpty) {
      await widget.store.setItemTags(newItem.id, _pendingTags);
    }
    if (mounted) context.pop();
  }

  /// Dialog for entering tags (comma-separated); updates the pending list.
  Future<void> _editPendingTags() async {
    final controller =
        TextEditingController(text: _pendingTags.join(', '));
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('标签'),
        content: TextField(
          controller: controller,
          autofocus: true,
          decoration: const InputDecoration(
            hintText: '输入标签，多个用逗号分隔',
            border: OutlineInputBorder(),
          ),
          onSubmitted: (_) => Navigator.pop(dialogContext, true),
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
    final tags = controller.text
        .split(RegExp(r'[，,、]'))
        .map((t) => t.trim())
        .where((t) => t.isNotEmpty)
        .toSet()
        .toList();
    setState(() => _pendingTags = tags);
  }

  String get _platformLabel =>
      _site.text.trim().isEmpty ? '网页' : _site.text.trim();

  bool get _signedIn => widget.store.isSignedIn;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.surfaceHigh,
      body: CallbackShortcuts(
        bindings: {
          const SingleActivator(LogicalKeyboardKey.enter, control: true):
              () => _save(localOnly: !_signedIn),
        },
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(AppSpacing.lg),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 672),
              child: Container(
                clipBehavior: Clip.antiAlias,
                decoration: BoxDecoration(
                  color: AppColors.surfaceLowest,
                  borderRadius: BorderRadius.circular(AppRadius.xl),
                  border: Border.all(color: AppColors.outlineVariant),
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    _buildHeader(),
                    _buildUrlBar(),
                    Padding(
                      padding: const EdgeInsets.all(AppSpacing.lg),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          _buildTitleField(),
                          const SizedBox(height: AppSpacing.lg),
                          _buildAiSection(),
                          const SizedBox(height: AppSpacing.lg),
                          _buildPreviewSection(),
                          if (_status != null) ...[
                            const SizedBox(height: AppSpacing.sm),
                            Text(
                              _status!,
                              style: AppTextStyles.bodySm.copyWith(
                                color: AppColors.onSurfaceVariant,
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                    _buildFooter(),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildHeader() {
    final recognized = _preview != null;
    return Container(
      padding: const EdgeInsets.all(AppSpacing.md),
      decoration: const BoxDecoration(
        color: AppColors.surfaceLow,
        border: Border(bottom: BorderSide(color: AppColors.outlineVariant)),
      ),
      child: Row(
        children: [
          Container(
            width: 28,
            height: 28,
            decoration: BoxDecoration(
              color: AppColors.primary,
              borderRadius: BorderRadius.circular(AppRadius.sm),
            ),
            child: const Icon(Icons.bolt, size: 16, color: AppColors.onPrimary),
          ),
          const SizedBox(width: AppSpacing.sm),
          Text('快捷剪藏', style: AppTextStyles.titleMd),
          const Spacer(),
          StatusBadge(
            label: recognized ? '已识别正文与原网址' : '等待解析',
            icon: recognized
                ? Icons.check_circle_outline
                : Icons.hourglass_top_outlined,
            success: recognized,
          ),
          const SizedBox(width: AppSpacing.sm),
          IconButton(
            tooltip: '关闭弹窗',
            icon: const Icon(Icons.close, size: 18),
            color: AppColors.onSurfaceVariant,
            onPressed: () => context.pop(),
          ),
        ],
      ),
    );
  }

  Widget _buildUrlBar() {
    return Container(
      padding: const EdgeInsets.all(AppSpacing.md),
      decoration: const BoxDecoration(
        color: AppColors.surface,
        border: Border(bottom: BorderSide(color: AppColors.outlineVariant)),
      ),
      child: Row(
        children: [
          SourceBadge(label: _platformLabel, icon: Icons.code),
          const SizedBox(width: AppSpacing.sm),
          Expanded(
            child: TextField(
              controller: _url,
              keyboardType: TextInputType.url,
              style: AppTextStyles.monoSm,
              onChanged: (_) => _onUrlChanged(),
              onSubmitted: (_) => _autoPreview(),
              decoration: InputDecoration(
                hintText: 'https://example.com/article',
                hintStyle: AppTextStyles.monoSm.copyWith(
                  color: AppColors.onSurfaceVariant,
                ),
                errorText: _urlError,
                filled: true,
                fillColor: AppColors.surfaceLowest,
                isDense: true,
                contentPadding: const EdgeInsets.symmetric(
                  horizontal: AppSpacing.sm,
                  vertical: AppSpacing.sm,
                ),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(AppRadius.sm),
                  borderSide: const BorderSide(color: AppColors.outlineVariant),
                ),
              ),
            ),
          ),
          const SizedBox(width: AppSpacing.sm),
          TextButton(
            onPressed: _parsing ? null : _autoPreview,
            child: Text(_parsing ? '解析中…' : '重新抓取'),
          ),
        ],
      ),
    );
  }

  Widget _buildTitleField() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          '剪藏标题',
          style: AppTextStyles.labelMd.copyWith(
            color: AppColors.onSurfaceVariant,
          ),
        ),
        const SizedBox(height: AppSpacing.xs),
        TextField(
          controller: _title,
          style: AppTextStyles.titleMd,
          decoration: InputDecoration(
            hintText: '页面标题或自定义标题',
            filled: true,
            fillColor: AppColors.surfaceLowest,
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(AppRadius.sm),
              borderSide: const BorderSide(color: AppColors.outlineVariant),
            ),
          ),
        ),
      ],
    );
  }

  /// AI section: summary and category are generated after capture, so before
  /// save this block only shows a placeholder and a non-operable category label.
  Widget _buildAiSection() {
    return Container(
      padding: const EdgeInsets.all(AppSpacing.md),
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
              const Icon(
                Icons.auto_awesome,
                size: 16,
                color: AppColors.tertiary,
              ),
              const SizedBox(width: AppSpacing.xs),
              Text('AI 自动整理', style: AppTextStyles.titleSm),
              const Spacer(),
              Text(
                '保存后生成',
                style: AppTextStyles.monoSm.copyWith(
                  color: AppColors.onSurfaceVariant,
                ),
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.sm),
          Text(
            '保存后由 AI 自动整理摘要与分类；当前不会预先展示定稿摘要。',
            style: AppTextStyles.bodyMd.copyWith(
              color: AppColors.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: AppSpacing.md),
          Row(
            children: [
              Text(
                '自动分类',
                style: AppTextStyles.labelMd.copyWith(
                  color: AppColors.onSurfaceVariant,
                ),
              ),
              const SizedBox(width: AppSpacing.sm),
              Expanded(
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: AppSpacing.sm,
                    vertical: AppSpacing.xs + 2,
                  ),
                  decoration: BoxDecoration(
                    color: AppColors.surfaceLowest,
                    borderRadius: BorderRadius.circular(AppRadius.sm),
                    border: Border.all(color: AppColors.outlineVariant),
                  ),
                  child: Text(
                    '未分类（保存后生成）',
                    style: AppTextStyles.labelMd.copyWith(
                      color: AppColors.onSurfaceVariant,
                    ),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.sm),
          Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              Text(
                '标签',
                style: AppTextStyles.labelMd.copyWith(
                  color: AppColors.onSurfaceVariant,
                ),
              ),
              const SizedBox(width: AppSpacing.sm),
              Expanded(
                child: Wrap(
                  spacing: AppSpacing.xs,
                  runSpacing: AppSpacing.xs,
                  children: [
                    for (final tag in _pendingTags)
                      TagChip(
                        label: '#$tag',
                        onRemove: () =>
                            setState(() => _pendingTags.remove(tag)),
                      ),
                    if (_pendingTags.isEmpty)
                      Text(
                        '暂无标签',
                        style: AppTextStyles.bodySm.copyWith(
                          color: AppColors.onSurfaceVariant,
                        ),
                      ),
                  ],
                ),
              ),
              TextButton(onPressed: _editPendingTags, child: const Text('+ 添加')),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildPreviewSection() {
    final wordCount = _content.text.trim().length;
    final paragraphs = _paragraphs();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Container(
              padding: const EdgeInsets.all(AppSpacing.xs),
              decoration: BoxDecoration(
                color: AppColors.surfaceContainer,
                borderRadius: BorderRadius.circular(AppRadius.sm),
              ),
              child: Row(
                children: [
                  _TabButton(
                    label: '正文预览',
                    active: !_showSource,
                    onTap: () => setState(() => _showSource = false),
                  ),
                  _TabButton(
                    label: 'Markdown 源码',
                    active: _showSource,
                    onTap: () => setState(() => _showSource = true),
                  ),
                ],
              ),
            ),
            const Spacer(),
            Text(
              '$wordCount 字',
              style: AppTextStyles.monoSm.copyWith(
                color: AppColors.onSurfaceVariant,
              ),
            ),
          ],
        ),
        const SizedBox(height: AppSpacing.sm),
        Container(
          width: double.infinity,
          padding: const EdgeInsets.all(AppSpacing.md),
          decoration: BoxDecoration(
            color: AppColors.surfaceLow,
            borderRadius: BorderRadius.circular(AppRadius.md),
            border: Border.all(color: AppColors.outlineVariant),
          ),
          child: _showSource
              ? SelectableText(
                  _content.text.isEmpty
                      ? '源码将显示抓取到的页面原始纯文本。'
                      : _content.text,
                  style: AppTextStyles.monoSm.copyWith(
                    color: AppColors.onSurfaceVariant,
                  ),
                )
              : paragraphs.isEmpty
                  ? Text(
                      '正文预览将显示抓取到的页面内容；也可以切换到源码查看原始文本。',
                      style: AppTextStyles.bodySm.copyWith(
                        color: AppColors.onSurfaceVariant,
                      ),
                    )
                  : Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        for (final paragraph in paragraphs)
                          Padding(
                            padding: EdgeInsets.only(
                              bottom: paragraph == paragraphs.last
                                  ? 0
                                  : AppSpacing.md,
                            ),
                            child: Text(
                              paragraph,
                              style: AppTextStyles.bodySm.copyWith(
                                color: AppColors.onSurfaceVariant,
                                height: 1.6,
                              ),
                            ),
                          ),
                      ],
                    ),
        ),
      ],
    );
  }

  Widget _buildFooter() {
    final primaryLabel = _signedIn ? '保存并同步' : '仅保存到本地';
    return Container(
      padding: const EdgeInsets.all(AppSpacing.md),
      decoration: const BoxDecoration(
        color: AppColors.surfaceLow,
        border: Border(top: BorderSide(color: AppColors.outlineVariant)),
      ),
      child: Row(
        children: [
          const Icon(Icons.folder, size: 16, color: AppColors.onSurfaceVariant),
          const SizedBox(width: AppSpacing.xs),
          Text(
            'Vault: 个人知识库',
            style: AppTextStyles.monoSm.copyWith(
              color: AppColors.onSurfaceVariant,
            ),
          ),
          const Spacer(),
          AppSecondaryButton(
            label: '仅存本地',
            onPressed: _saving ? null : () => _save(localOnly: true),
          ),
          const SizedBox(width: AppSpacing.sm),
          AppPrimaryButton(
            label: primaryLabel,
            trailing: const _CaptureKbd('Ctrl+↵'),
            onPressed: _saving ? null : () => _save(localOnly: _signedIn),
          ),
        ],
      ),
    );
  }
}

class _TabButton extends StatelessWidget {
  const _TabButton({
    required this.label,
    required this.active,
    required this.onTap,
  });

  final String label;
  final bool active;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: active ? AppColors.surfaceLowest : Colors.transparent,
      borderRadius: BorderRadius.circular(AppRadius.sm),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(AppRadius.sm),
        child: Padding(
          padding: const EdgeInsets.symmetric(
            horizontal: AppSpacing.md,
            vertical: AppSpacing.xs + 2,
          ),
          child: Text(
            label,
            style: AppTextStyles.labelSm.copyWith(
              color: active ? AppColors.onSurface : AppColors.onSurfaceVariant,
            ),
          ),
        ),
      ),
    );
  }
}

class _CaptureKbd extends StatelessWidget {
  const _CaptureKbd(this.label);

  final String label;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(
        horizontal: AppSpacing.sm,
        vertical: 2,
      ),
      decoration: BoxDecoration(
        color: AppColors.surfaceContainer,
        borderRadius: BorderRadius.circular(AppRadius.sm),
      ),
      child: Text(
        label,
        style: AppTextStyles.monoSm.copyWith(color: AppColors.onSurfaceVariant),
      ),
    );
  }
}
