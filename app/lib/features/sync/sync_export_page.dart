import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:go_router/go_router.dart';

import '../../app/ui/pick_components.dart';
import '../../state/clip_store.dart';
import '../settings/sync_channels.dart';
import 'import_failure_list.dart';

/// Multi-device sync and import/export screen aligned with
/// `docs/stitch_ui/_4/code.html`.
///
/// Sync channels and third-party importers come from the declarative
/// [SyncChannel] / [ExternalImporter] model: unavailable entries render
/// disabled with their blocker note instead of calling a missing network
/// client. Local file import and the existing exporter formats stay wired to
/// the store; remote WebDAV / S3 / LAN / Notion etc. are placeholders.
class SyncExportPage extends StatefulWidget {
  const SyncExportPage({super.key, required this.store});

  final ClipStore store;

  @override
  State<SyncExportPage> createState() => _SyncExportPageState();
}

class _SyncExportPageState extends State<SyncExportPage> {
  bool _busy = false;
  bool _exporting = false;
  bool _cancelled = false;
  int _importDone = 0;
  int _importTotal = 0;
  String _importCurrent = '';
  String? _message;
  bool _messageIsError = false;
  String? _exportPath;
  BatchImportResult? _batchResult;

  ClipStore get store => widget.store;

  Future<void> _syncNow() async {
    setState(() {
      _busy = true;
      _message = null;
    });
    try {
      // Refreshes the local store; a real remote push/pull requires a signed-in
      // Supabase session, which the sandbox does not provide.
      await store.load();
      if (!mounted) return;
      setState(() {
        _message = store.isSignedIn
            ? '已刷新本地数据，并与登录账号同步。'
            : '已刷新本地数据；当前为本地模式，未发起云端同步。';
        _messageIsError = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _message = '同步刷新失败：$e';
        _messageIsError = true;
      });
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _pickAndImport() {
    return _pickAndImportPaths(() async {
      final files = await FilePicker.pickFiles(
        type: FileType.custom,
        allowedExtensions: ['html', 'htm', 'json', 'csv', 'txt', 'md', 'markdown'],
      );
      return files.map((file) => file.path).whereType<String>().toList();
    });
  }

  Future<void> _pickFolderAndImport() {
    return _pickAndImportPaths(() async {
      final directoryUri = await FilePicker.pickDirectory(
        dialogTitle: '选择包含 Markdown、书签或 CSV 导出文件的文件夹',
      );
      final directory = directoryUri?.toFilePath();
      return directory == null ? <String>[] : [directory];
    });
  }

  Future<void> _pickAndImportPaths(
    Future<List<String>> Function() pickPaths,
  ) async {
    setState(() {
      _busy = true;
      _cancelled = false;
      _importDone = 0;
      _importTotal = 0;
      _importCurrent = '';
      _batchResult = null;
      _message = null;
    });
    try {
      final paths = await pickPaths();
      if (paths.isEmpty) return;

      final result = await store.importFromFiles(
        paths,
        onProgress: (done, total, current) {
          if (!mounted) return;
          setState(() {
            _importDone = done;
            _importTotal = total;
            _importCurrent = current;
          });
        },
        shouldCancel: () => _cancelled,
      );
      if (!mounted) return;
      setState(() {
        _batchResult = result;
        _message = _batchImportMessage(result);
        _messageIsError = result.failedFiles > 0;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _message = '导入失败：$e';
        _messageIsError = true;
      });
    } finally {
      if (mounted) {
        setState(() {
          _busy = false;
          _cancelled = false;
        });
      }
    }
  }

  String _batchImportMessage(BatchImportResult result) {
    final base = result.cancelled
        ? '已取消导入：新增 ${result.totalAdded} 条，跳过重复 ${result.totalSkipped} 条'
              '（共解析 ${result.totalParsed} 条）；尚未写入的记录与后续文件已停止。'
        : '导入完成：新增 ${result.totalAdded} 条，跳过重复 ${result.totalSkipped} 条'
              '（共解析 ${result.totalParsed} 条）。';
    if (result.failedFiles == 0) return base;
    final failed = result.files
        .where((file) => file.error != null)
        .map((file) => file.fileName)
        .take(3)
        .join('、');
    final suffix = result.failedFiles > 3
        ? '等 ${result.failedFiles} 个文件'
        : failed;
    return '$base 失败文件：$suffix。';
  }

  Future<void> _export(String format) async {
    setState(() {
      _exporting = true;
      _message = null;
    });
    try {
      final file = await store.exporter.exportToFile(store.items, format);
      if (!mounted) return;
      setState(() {
        _exportPath = file.path;
        _exporting = false;
      });
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('已导出：${file.path}')));
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _message = '导出失败：$e';
        _messageIsError = true;
        _exporting = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _SyncRail(onHome: () => context.go('/')),
          Expanded(
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(AppSpacing.pageMargin),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _buildHeader(),
                  const SizedBox(height: AppSpacing.section),
                  _buildVaultCard(),
                  const SizedBox(height: AppSpacing.section),
                  _buildEnrichmentCard(),
                  const SizedBox(height: AppSpacing.section),
                  LayoutBuilder(
                    builder: (context, constraints) {
                      final wide = constraints.maxWidth >= 900;
                      final importCard = _buildImportCard();
                      final exportCard = _buildExportCard();
                      if (!wide) {
                        return Column(
                          children: [
                            importCard,
                            const SizedBox(height: AppSpacing.lg),
                            exportCard,
                          ],
                        );
                      }
                      return Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Expanded(child: importCard),
                          const SizedBox(width: AppSpacing.lg),
                          Expanded(child: exportCard),
                        ],
                      );
                    },
                  ),
                  if (_message != null) ...[
                    const SizedBox(height: AppSpacing.lg),
                    Text(
                      _message!,
                      style: AppTextStyles.bodySm.copyWith(
                        color: _messageIsError
                            ? AppColors.error
                            : AppColors.onSuccessContainer,
                      ),
                    ),
                  ],
                  if (_batchResult != null &&
                      _batchResult!.failedFiles > 0) ...[
                    const SizedBox(height: AppSpacing.sm),
                    ImportFailureList(result: _batchResult!),
                  ],
                  if (_exportPath != null) ...[
                    const SizedBox(height: AppSpacing.sm),
                    Text(
                      '导出路径：$_exportPath',
                      style: AppTextStyles.monoSm.copyWith(
                        color: AppColors.onSurfaceVariant,
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildHeader() {
    return Row(
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('多端同步与数据导入导出', style: AppTextStyles.headlineLg),
              const SizedBox(height: AppSpacing.xs),
              Text(
                '本地优先存储所有 Markdown 正文与原始网址，支持按需配置云端同步与全量迁移。',
                style: AppTextStyles.bodyMd.copyWith(
                  color: AppColors.onSurfaceVariant,
                ),
              ),
            ],
          ),
        ),
        const SizedBox(width: AppSpacing.lg),
        AppPrimaryButton(
          label: '立即同步',
          icon: Icons.sync,
          onPressed: _busy ? null : _syncNow,
        ),
      ],
    );
  }

  Widget _buildVaultCard() {
    final channels = SyncChannel.channels
        .where((c) => ['webdav', 's3', 'lan'].contains(c.id))
        .toList();
    return Container(
      padding: const EdgeInsets.all(AppSpacing.xl),
      decoration: BoxDecoration(
        color: AppColors.surfaceLowest,
        borderRadius: BorderRadius.circular(AppRadius.md),
        border: Border.all(color: AppColors.outlineVariant),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Text('本地 Vault 与云端同步', style: AppTextStyles.headlineMd),
              const Spacer(),
              StatusBadge(
                label: store.isSignedIn ? '已连接云端' : '本地模式',
                icon: store.isSignedIn
                    ? Icons.cloud_done_outlined
                    : Icons.cloud_off_outlined,
                success: store.isSignedIn,
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.lg),
          Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('本地知识库路径', style: AppTextStyles.labelMd),
                    const SizedBox(height: AppSpacing.xs),
                    TextField(
                      readOnly: true,
                      decoration: InputDecoration(
                        hintText: '本地知识库路径（目录选择器尚未接入）',
                        filled: true,
                        fillColor: AppColors.surfaceLow,
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(AppRadius.sm),
                          borderSide: const BorderSide(
                            color: AppColors.outlineVariant,
                          ),
                        ),
                      ),
                      style: AppTextStyles.monoMd,
                    ),
                  ],
                ),
              ),
              const SizedBox(width: AppSpacing.md),
              AppSecondaryButton(label: '更改目录', onPressed: null),
              const SizedBox(width: AppSpacing.sm),
              AppSecondaryButton(label: '打开文件夹', onPressed: null),
            ],
          ),
          const SizedBox(height: AppSpacing.lg),
          Row(
            children: [
              for (final channel in channels)
                Expanded(
                  child: Padding(
                    padding: EdgeInsets.only(
                      right: channel == channels.last ? 0 : AppSpacing.md,
                    ),
                    child: _ChannelCard(channel: channel),
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }

  /// Background AI / embedding queue visibility: waiting, running and
  /// terminal-failure counts, rebuilt whenever the queue reports a change.
  Widget _buildEnrichmentCard() {
    return AnimatedBuilder(
      animation: store,
      builder: (context, _) {
        final pending = store.enrichmentPendingCount;
        final active = store.enrichmentActiveCount;
        final retrying = store.enrichmentRetryingCount;
        final enrichmentFailures = store.enrichmentFailureEntries;
        final failed = enrichmentFailures.length;
        final failureMessage = failed > 0
            ? enrichmentFailures.first.message
            : null;
        final embeddingFailures = store.embeddingFailureEntries;
        final embeddingFailed = embeddingFailures.length;
        final embeddingMessage = embeddingFailed > 0
            ? embeddingFailures.first.message
            : null;
        final enrichmentPending = store.enrichmentPendingIds;
        final enrichmentActive = store.enrichmentActiveIds;
        final embeddingPending = store.embeddingPendingIds;
        final embeddingActive = store.embeddingActiveIds;
        final busy = pending + active > 0;
        final statusLabel = failed > 0
            ? '失败 $failed'
            : retrying > 0
            ? '重试 $retrying'
            : busy
            ? '处理中 $active'
            : '空闲';
        final statusIcon = failed > 0
            ? Icons.error_outline
            : busy
            ? Icons.hourglass_top
            : Icons.check_circle_outline;
        return Container(
          padding: const EdgeInsets.all(AppSpacing.lg),
          decoration: BoxDecoration(
            color: AppColors.surfaceLowest,
            borderRadius: BorderRadius.circular(AppRadius.md),
            border: Border.all(color: AppColors.outlineVariant),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Container(
                    width: 32,
                    height: 32,
                    decoration: BoxDecoration(
                      color: AppColors.surfaceContainer,
                      borderRadius: BorderRadius.circular(AppRadius.sm),
                    ),
                    child: const Icon(
                      Icons.auto_awesome,
                      size: 18,
                      color: AppColors.primary,
                    ),
                  ),
                  const SizedBox(width: AppSpacing.sm),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('后台 AI 处理状态', style: AppTextStyles.titleMd),
                        Text(
                          '概要分类与向量嵌入的后台队列进度',
                          style: AppTextStyles.bodySm.copyWith(
                            color: AppColors.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ),
                  ),
                  StatusBadge(
                    label: statusLabel,
                    icon: statusIcon,
                    success: failed == 0 && !busy,
                  ),
                ],
              ),
              const SizedBox(height: AppSpacing.lg),
              Row(
                children: [
                  Expanded(
                    child: _QueueStat(
                      label: '待处理',
                      count: pending,
                      highlight: false,
                    ),
                  ),
                  Expanded(
                    child: _QueueStat(
                      label: '处理中',
                      count: active,
                      highlight: false,
                    ),
                  ),
                  Expanded(
                    child: _QueueStat(
                      label: '重试中',
                      count: retrying,
                      highlight: false,
                    ),
                  ),
                  Expanded(
                    child: _QueueStat(
                      label: '失败',
                      count: failed,
                      highlight: failed > 0,
                    ),
                  ),
                ],
              ),
              if (enrichmentPending.isNotEmpty ||
                  enrichmentActive.isNotEmpty ||
                  embeddingPending.isNotEmpty ||
                  embeddingActive.isNotEmpty) ...[
                const SizedBox(height: AppSpacing.sm),
                for (final id in enrichmentPending.take(3))
                  Padding(
                    padding: const EdgeInsets.only(top: AppSpacing.xs),
                    child: _QueueJobRow(
                      label: _queueJobLabel(id),
                      active: false,
                      onCancel: () => store.cancelEnrichment(id),
                    ),
                  ),
                for (final id in enrichmentActive.take(3))
                  Padding(
                    padding: const EdgeInsets.only(top: AppSpacing.xs),
                    child: _QueueJobRow(
                      label: _queueJobLabel(id),
                      active: true,
                    ),
                  ),
                for (final id in embeddingPending.take(3))
                  Padding(
                    padding: const EdgeInsets.only(top: AppSpacing.xs),
                    child: _QueueJobRow(
                      label: _queueJobLabel(id),
                      active: false,
                      onCancel: () => store.cancelEmbedding(id),
                    ),
                  ),
                for (final id in embeddingActive.take(3))
                  Padding(
                    padding: const EdgeInsets.only(top: AppSpacing.xs),
                    child: _QueueJobRow(
                      label: _queueJobLabel(id),
                      active: true,
                    ),
                  ),
              ],
              if (failed > 0) ...[
                const SizedBox(height: AppSpacing.sm),
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        failureMessage ?? '部分条目整理失败，可在列表中重试',
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: AppTextStyles.bodySm.copyWith(
                          color: AppColors.onSurfaceVariant,
                        ),
                      ),
                    ),
                    const SizedBox(width: AppSpacing.sm),
                    TextButton.icon(
                      onPressed: () {
                        final messenger = ScaffoldMessenger.of(context);
                        store.retryFailedEnrichment().then((retried) {
                          messenger.showSnackBar(
                            SnackBar(content: Text('已重新排队 $retried 条整理任务')),
                          );
                        });
                      },
                      icon: const Icon(Icons.refresh_outlined, size: 18),
                      label: const Text('重试失败'),
                    ),
                    TextButton.icon(
                      onPressed: () async {
                        final messenger = ScaffoldMessenger.of(context);
                        final count = store.visibleEnrichmentFailureCount;
                        await store.dismissAllEnrichmentFailures();
                        messenger.showSnackBar(
                          SnackBar(content: Text('已忽略 $count 条失败记录')),
                        );
                      },
                      icon: const Icon(
                        Icons.cleaning_services_outlined,
                        size: 18,
                      ),
                      label: const Text('忽略失败'),
                    ),
                  ],
                ),
              ],
              if (embeddingFailed > 0) ...[
                const SizedBox(height: AppSpacing.sm),
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        embeddingMessage ?? '部分条目向量嵌入失败，可在列表中重试',
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: AppTextStyles.bodySm.copyWith(
                          color: AppColors.onSurfaceVariant,
                        ),
                      ),
                    ),
                    const SizedBox(width: AppSpacing.sm),
                    TextButton.icon(
                      onPressed: () {
                        final messenger = ScaffoldMessenger.of(context);
                        store.retryFailedEmbedding().then((retried) {
                          messenger.showSnackBar(
                            SnackBar(content: Text('已重新排队 $retried 条向量任务')),
                          );
                        });
                      },
                      icon: const Icon(Icons.refresh_outlined, size: 18),
                      label: const Text('重试向量'),
                    ),
                    TextButton.icon(
                      onPressed: () async {
                        final messenger = ScaffoldMessenger.of(context);
                        final count = store.visibleEmbeddingFailureCount;
                        await store.dismissAllEmbeddingFailures();
                        messenger.showSnackBar(
                          SnackBar(content: Text('已忽略 $count 条向量失败记录')),
                        );
                      },
                      icon: const Icon(
                        Icons.cleaning_services_outlined,
                        size: 18,
                      ),
                      label: const Text('忽略失败'),
                    ),
                  ],
                ),
              ],
            ],
          ),
        );
      },
    );
  }

  /// Readable label for a background queue job: the listed item's title,
  /// its URL, or a short id when the item is no longer listed.
  String _queueJobLabel(String id) {
    final item = store.itemById(id);
    if (item == null) {
      return id.length <= 8 ? id : '${id.substring(0, 8)}…';
    }
    final title = item.title.trim();
    if (title.isNotEmpty) return title;
    final url = item.canonicalUrl.trim();
    return url.isEmpty ? id : url;
  }

  Widget _buildImportCard() {
    final rows = [
      _ImportRow(
        label: 'Markdown / Obsidian 笔记文件',
        action: _busy ? '导入中' : '选择文件',
        enabled: !_busy,
        note: '支持 .md 笔记正文、YAML front matter 中的原链接、标签、集合、作者与日期。',
        onTap: _pickAndImport,
      ),
      _ImportRow(
        label: 'Markdown / Obsidian 文件夹',
        action: _busy ? '导入中' : '选择文件夹',
        enabled: !_busy,
        note: '递归扫描文件夹中的 .md、.markdown、书签 HTML、JSON、CSV 和 TXT；跳过 .git、.obsidian 等隐藏目录。',
        onTap: _pickFolderAndImport,
      ),
      const _ImportRow(
        label: 'Notion / Readwise / Pocket CSV',
        action: '导入文件',
        enabled: false,
        note: '服务端接入占位：当前版本不发起 Notion / Readwise / Pocket 网络请求。',
      ),
      _ImportRow(
        label: 'Chrome / Edge 书签及 CSV / 链接清单',
        action: _busy ? '导入中' : '批量选择',
        enabled: !_busy,
        note: '可一次选择多个书签 HTML、JSON、CSV、TXT 或 Markdown 文件。',
        onTap: _pickAndImport,
      ),
    ];
    return _ActionCard(
      icon: Icons.upload_outlined,
      title: '多平台数据导入',
      subtitle: '自动保留原网址并触发 AI 补全概要与标签',
      child: Column(
        children: [
          for (final row in rows)
            Padding(
              padding: const EdgeInsets.only(bottom: AppSpacing.sm),
              child: _ImportRowView(
                row: row,
                onTap: row.enabled && !_busy ? row.onTap : null,
              ),
            ),
          AnimatedBuilder(
            animation: store,
            builder: (context, _) {
              final pending = store.importPendingCount;
              final running = store.importRunningCount;
              final failed = store.importFailedCount;
              final entries = store.importFailedEntries;
              final pendingEntries = store.importPendingEntries;
              return Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (_busy && pending + running > 0) ...[
                    const SizedBox(height: AppSpacing.sm),
                    Row(
                      children: [
                        Expanded(
                          child: _QueueStat(
                            label: '待处理',
                            count: pending,
                            highlight: false,
                          ),
                        ),
                        Expanded(
                          child: _QueueStat(
                            label: '处理中',
                            count: running,
                            highlight: false,
                          ),
                        ),
                        Expanded(
                          child: _QueueStat(
                            label: '失败',
                            count: failed,
                            highlight: failed > 0,
                          ),
                        ),
                      ],
                    ),
                  ],
                  if (_busy) ...[
                    const SizedBox(height: AppSpacing.sm),
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            _importTotal == 0
                                ? '正在准备导入...'
                                : '已处理 $_importDone/$_importTotal'
                                      '${_importCurrent.isEmpty ? '' : '：$_importCurrent'}',
                            style: AppTextStyles.bodySm.copyWith(
                              color: AppColors.onSurfaceVariant,
                            ),
                          ),
                        ),
                        AppSecondaryButton(
                          label: '取消',
                          onPressed: () => setState(() => _cancelled = true),
                        ),
                      ],
                    ),
                  ],
                  if (pendingEntries.isNotEmpty)
                    for (final entry in pendingEntries.take(3))
                      Padding(
                        padding: const EdgeInsets.only(top: AppSpacing.xs),
                        child: Row(
                          children: [
                            Expanded(
                              child: Text(
                                '${entry.title ?? entry.canonicalUrl}'
                                '（${entry.sourceFile}#${entry.sourceIndex}）',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: AppTextStyles.bodySm.copyWith(
                                  color: AppColors.onSurfaceVariant,
                                ),
                              ),
                            ),
                            IconButton(
                              tooltip: '取消该记录',
                              onPressed: () =>
                                  store.cancelImportPending(entry.id),
                              icon: const Icon(Icons.close, size: 18),
                              visualDensity: VisualDensity.compact,
                            ),
                          ],
                        ),
                      ),
                  if (failed > 0) ...[
                    const SizedBox(height: AppSpacing.sm),
                    for (final entry in entries.take(3))
                      Padding(
                        padding: const EdgeInsets.only(bottom: AppSpacing.xs),
                        child: Text(
                          '${entry.title ?? entry.canonicalUrl}'
                          '（${entry.sourceFile}#${entry.sourceIndex}）\n'
                          '${store.importFailureMessage(entry.id) ?? '导入失败'}',
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: AppTextStyles.bodySm.copyWith(
                            color: AppColors.error,
                          ),
                        ),
                      ),
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            '失败 $failed 条记录，可重试或清除',
                            style: AppTextStyles.bodySm.copyWith(
                              color: AppColors.onSurfaceVariant,
                            ),
                          ),
                        ),
                        TextButton.icon(
                          onPressed: () async {
                            final messenger = ScaffoldMessenger.of(context);
                            final retried = await store.retryImportFailed();
                            if (retried > 0) {
                              messenger.showSnackBar(
                                SnackBar(content: Text('已重新排队 $retried 条导入记录')),
                              );
                            }
                          },
                          icon: const Icon(Icons.refresh_outlined, size: 18),
                          label: const Text('重试导入'),
                        ),
                        TextButton.icon(
                          onPressed: () {
                            final count = store.importFailedCount;
                            store.clearAllImportFailed();
                            ScaffoldMessenger.of(context).showSnackBar(
                              SnackBar(content: Text('已清除 $count 条失败记录')),
                            );
                          },
                          icon: const Icon(
                            Icons.cleaning_services_outlined,
                            size: 18,
                          ),
                          label: const Text('清除导入记录'),
                        ),
                      ],
                    ),
                  ],
                ],
              );
            },
          ),
        ],
      ),
    );
  }

  Widget _buildExportCard() {
    final rows = [
      _ExportRow(
        label: '标准 Markdown + Frontmatter (.zip)',
        format: 'markdown',
        primary: true,
      ),
      _ExportRow(label: '结构化 JSON 归档 (含向量与摘要)', format: 'json', primary: false),
      _ExportRow(label: '单文件离线 HTML 阅读包', format: 'html', primary: false),
    ];
    return _ActionCard(
      icon: Icons.download_outlined,
      title: '全量与分类导出',
      subtitle: '含完整正文、YAML 元数据与本地图片附件',
      child: Column(
        children: [
          for (final row in rows)
            Padding(
              padding: const EdgeInsets.only(bottom: AppSpacing.sm),
              child: _ExportRowView(
                row: row,
                busy: _exporting,
                onTap: () => _export(row.format),
              ),
            ),
        ],
      ),
    );
  }
}

class _SyncRail extends StatelessWidget {
  const _SyncRail({required this.onHome});

  final VoidCallback onHome;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 240,
      decoration: const BoxDecoration(
        color: AppColors.surfaceLow,
        border: Border(right: BorderSide(color: AppColors.outlineVariant)),
      ),
      child: ListView(
        padding: const EdgeInsets.all(AppSpacing.md),
        children: [
          RailNavItem(icon: Icons.inbox_outlined, label: '全部剪藏', onTap: onHome),
          const SizedBox(height: AppSpacing.xs),
          const SizedBox(height: AppSpacing.xs),
          const RailNavItem(
            icon: Icons.sync_alt_outlined,
            label: '同步与导入导出',
            active: true,
          ),
          const SizedBox(height: AppSpacing.lg),
          const RailSectionHeader(label: '已连接设备'),
          const SizedBox(height: AppSpacing.xs),
          Container(
            padding: const EdgeInsets.symmetric(
              horizontal: AppSpacing.sm,
              vertical: AppSpacing.sm,
            ),
            decoration: BoxDecoration(
              color: AppColors.surfaceLowest,
              borderRadius: BorderRadius.circular(AppRadius.md),
              border: Border.all(color: AppColors.outlineVariant),
            ),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text('本机当前设备', style: AppTextStyles.bodySm),
                Text(
                  '当前',
                  style: AppTextStyles.monoSm.copyWith(
                    color: AppColors.success,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: AppSpacing.sm),
          Text(
            '其他设备的同步状态需登录云端账号后展示。',
            style: AppTextStyles.bodySm.copyWith(
              color: AppColors.onSurfaceVariant,
            ),
          ),
        ],
      ),
    );
  }
}

class _ChannelCard extends StatelessWidget {
  const _ChannelCard({required this.channel});

  final SyncChannel channel;

  String get _statusLabel {
    if (channel.isAvailable) return '已启用';
    return channel.id == 'lan' ? '待机中' : '未配置';
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(AppSpacing.md),
      decoration: BoxDecoration(
        color: channel.isAvailable
            ? AppColors.surfaceLow
            : AppColors.surfaceLowest,
        borderRadius: BorderRadius.circular(AppRadius.md),
        border: Border.all(
          color: channel.isAvailable
              ? AppColors.primary
              : AppColors.outlineVariant,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Expanded(
                child: Text(channel.label, style: AppTextStyles.titleSm),
              ),
              const SizedBox(width: AppSpacing.sm),
              Text(
                _statusLabel,
                style: AppTextStyles.labelSm.copyWith(
                  color: channel.isAvailable
                      ? AppColors.primary
                      : AppColors.onSurfaceVariant,
                ),
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.xs),
          Text(
            channel.isAvailable ? channel.description : channel.blocker!,
            style: AppTextStyles.bodySm.copyWith(
              color: AppColors.onSurfaceVariant,
            ),
            maxLines: 3,
            overflow: TextOverflow.ellipsis,
          ),
        ],
      ),
    );
  }
}

class _ActionCard extends StatelessWidget {
  const _ActionCard({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.child,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(AppSpacing.lg),
      decoration: BoxDecoration(
        color: AppColors.surfaceLowest,
        borderRadius: BorderRadius.circular(AppRadius.md),
        border: Border.all(color: AppColors.outlineVariant),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 32,
                height: 32,
                decoration: BoxDecoration(
                  color: AppColors.surfaceContainer,
                  borderRadius: BorderRadius.circular(AppRadius.sm),
                ),
                child: Icon(icon, size: 18, color: AppColors.primary),
              ),
              const SizedBox(width: AppSpacing.sm),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(title, style: AppTextStyles.titleMd),
                    Text(
                      subtitle,
                      style: AppTextStyles.bodySm.copyWith(
                        color: AppColors.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.lg),
          child,
        ],
      ),
    );
  }
}

class _QueueStat extends StatelessWidget {
  const _QueueStat({
    required this.label,
    required this.count,
    required this.highlight,
  });

  final String label;
  final int count;
  final bool highlight;

  @override
  Widget build(BuildContext context) {
    final color = highlight ? AppColors.error : AppColors.onSurface;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('$count', style: AppTextStyles.headlineMd.copyWith(color: color)),
        const SizedBox(height: AppSpacing.xs),
        Text(
          label,
          style: AppTextStyles.labelMd.copyWith(
            color: AppColors.onSurfaceVariant,
          ),
        ),
      ],
    );
  }
}

/// One waiting or running background queue job row. Active jobs show a
/// running marker only; waiting jobs expose a single cancel action.
class _QueueJobRow extends StatelessWidget {
  const _QueueJobRow({
    required this.label,
    required this.active,
    this.onCancel,
  });

  final String label;
  final bool active;
  final VoidCallback? onCancel;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Expanded(
          child: Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: AppTextStyles.bodySm.copyWith(
              color: AppColors.onSurfaceVariant,
            ),
          ),
        ),
        if (active)
          Padding(
            padding: const EdgeInsets.only(right: AppSpacing.sm),
            child: Text(
              '处理中',
              style: AppTextStyles.bodySm.copyWith(
                color: AppColors.onSurfaceVariant,
              ),
            ),
          )
        else
          IconButton(
            tooltip: '取消该记录',
            onPressed: onCancel,
            icon: const Icon(Icons.close, size: 18),
            visualDensity: VisualDensity.compact,
          ),
      ],
    );
  }
}

class _ImportRow {
  const _ImportRow({
    required this.label,
    required this.action,
    required this.enabled,
    required this.note,
    this.onTap,
  });

  final String label;
  final String action;
  final bool enabled;
  final String? note;
  final VoidCallback? onTap;
}

class _ImportRowView extends StatelessWidget {
  const _ImportRowView({required this.row, required this.onTap});

  final _ImportRow row;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(AppSpacing.md),
      decoration: BoxDecoration(
        color: AppColors.surfaceLow,
        borderRadius: BorderRadius.circular(AppRadius.sm),
        border: Border.all(color: AppColors.outlineVariant),
      ),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(row.label, style: AppTextStyles.bodyMd),
                if ((row.note ?? '').isNotEmpty)
                  Text(
                    row.note!,
                    style: AppTextStyles.bodySm.copyWith(
                      color: AppColors.onSurfaceVariant,
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(width: AppSpacing.sm),
          OutlinedButton(
            onPressed: onTap,
            style: OutlinedButton.styleFrom(
              foregroundColor: AppColors.primary,
              padding: const EdgeInsets.symmetric(
                horizontal: AppSpacing.sm,
                vertical: AppSpacing.xs,
              ),
            ),
            child: Text(row.action, style: AppTextStyles.labelSm),
          ),
        ],
      ),
    );
  }
}

class _ExportRow {
  const _ExportRow({
    required this.label,
    required this.format,
    required this.primary,
  });

  final String label;
  final String format;
  final bool primary;
}

class _ExportRowView extends StatelessWidget {
  const _ExportRowView({
    required this.row,
    required this.busy,
    required this.onTap,
  });

  final _ExportRow row;
  final bool busy;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(AppSpacing.md),
      decoration: BoxDecoration(
        color: AppColors.surfaceLow,
        borderRadius: BorderRadius.circular(AppRadius.sm),
        border: Border.all(color: AppColors.outlineVariant),
      ),
      child: Row(
        children: [
          Expanded(child: Text(row.label, style: AppTextStyles.bodyMd)),
          const SizedBox(width: AppSpacing.sm),
          row.primary
              ? FilledButton(
                  onPressed: busy ? null : onTap,
                  style: FilledButton.styleFrom(
                    backgroundColor: AppColors.primary,
                    padding: const EdgeInsets.symmetric(
                      horizontal: AppSpacing.sm,
                      vertical: AppSpacing.xs,
                    ),
                  ),
                  child: Text('导出', style: AppTextStyles.labelSm),
                )
              : OutlinedButton(
                  onPressed: busy ? null : onTap,
                  style: OutlinedButton.styleFrom(
                    padding: const EdgeInsets.symmetric(
                      horizontal: AppSpacing.sm,
                      vertical: AppSpacing.xs,
                    ),
                  ),
                  child: Text('导出', style: AppTextStyles.labelSm),
                ),
        ],
      ),
    );
  }
}
