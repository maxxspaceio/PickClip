import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';

import '../../app/ui/pick_components.dart';
import '../../core/utils/url_normalizer.dart';
import '../../services/link_preview/link_metadata.dart';
import '../../state/clip_store.dart';

/// Floating quick-clipper panel aligned with `docs/stitch_ui/_2/code.html`.
///
/// Visual shell only: category / tag suggestions and the "AI 自动处理结果"
/// summary are rendered as placeholders. The sandbox has no AI backend or
/// real Supabase session, so this page does not fabricate classification,
/// tags, sync status or timing; existing link preview and local capture
/// behavior are preserved.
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

  Future<void> _save() async {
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
    await widget.store.capture(
      url: url,
      title: _title.text.trim().isEmpty ? null : _title.text.trim(),
      content: _content.text.trim().isEmpty ? null : _content.text.trim(),
      siteName: _site.text.trim().isEmpty ? null : _site.text.trim(),
      author: meta?.author,
      publishedAt: meta?.publishedAt,
      siteFavicon: meta?.favicon,
      wordCount: meta?.wordCount,
      readingMinutes: meta?.readingMinutes,
    );
    if (mounted) context.pop();
  }

  String get _platformLabel =>
      _site.text.trim().isEmpty ? '网页' : _site.text.trim();

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.surfaceHigh,
      body: CallbackShortcuts(
        bindings: {
          const SingleActivator(LogicalKeyboardKey.enter, control: true): _save,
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
          const SizedBox(width: AppSpacing.sm),
          const _CaptureKbd('Ctrl+Shift+C'),
          const Spacer(),
          StatusBadge(
            label: recognized ? '已识别正文与原网址' : '等待解析',
            icon: recognized
                ? Icons.check_circle_outline
                : Icons.cloud_off_outlined,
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

  /// Placeholder AI section: category and tag suggestion rows mirror the Stitch
  /// layout but are not wired to a classifier backend in this version.
  Widget _buildAiSection() {
    final summary = _content.text.trim().isEmpty
        ? '页面解析结果将显示在这里；当前版本未接入 AI 概要后端。'
        : _content.text.trim();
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
              Text('AI 自动处理结果', style: AppTextStyles.titleSm),
              const Spacer(),
              Text(
                '本地预览',
                style: AppTextStyles.monoSm.copyWith(
                  color: AppColors.onSurfaceVariant,
                ),
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.sm),
          Text(
            summary,
            style: AppTextStyles.bodyMd.copyWith(
              color: AppColors.onSurfaceVariant,
            ),
            maxLines: 3,
            overflow: TextOverflow.ellipsis,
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
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text('未分类', style: AppTextStyles.labelMd),
                      const Icon(
                        Icons.expand_more,
                        size: 16,
                        color: AppColors.onSurfaceVariant,
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.sm),
          Row(
            children: [
              Text(
                '自动标签',
                style: AppTextStyles.labelMd.copyWith(
                  color: AppColors.onSurfaceVariant,
                ),
              ),
              const SizedBox(width: AppSpacing.sm),
              Text(
                '暂无自动标签',
                style: AppTextStyles.bodySm.copyWith(
                  color: AppColors.onSurfaceVariant,
                ),
              ),
              const Spacer(),
              TextButton(onPressed: () {}, child: const Text('+ 添加')),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildPreviewSection() {
    final wordCount = _content.text.trim().length;
    final body = _content.text.trim().isEmpty
        ? '正文预览将显示抓取到的页面内容；也可以直接在下方编辑备注。'
        : _content.text.trim();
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
          child: TextField(
            controller: _content,
            minLines: 5,
            maxLines: 12,
            onChanged: (_) => setState(() {}),
            style: (_showSource ? AppTextStyles.monoSm : AppTextStyles.bodySm)
                .copyWith(color: AppColors.onSurfaceVariant),
            decoration: InputDecoration(
              hintText: body,
              border: InputBorder.none,
              isDense: true,
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildFooter() {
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
          AppSecondaryButton(label: '仅存本地', onPressed: _saving ? null : _save),
          const SizedBox(width: AppSpacing.sm),
          AppPrimaryButton(
            label: '保存并同步',
            trailing: const _CaptureKbd('Ctrl+↵'),
            onPressed: _saving ? null : _save,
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
