import 'package:file_picker/file_picker.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import '../../app/theme.dart';
import '../../data/remote/oauth.dart';
import '../../data/remote/supabase_client.dart';
import '../../state/clip_store.dart';
import '../sync/import_failure_list.dart';
import 'sync_channels.dart';

class SettingsPage extends StatefulWidget {
  const SettingsPage({super.key, required this.store});

  final ClipStore store;

  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<SettingsPage> {
  final _emailController = TextEditingController();
  final _passwordController = TextEditingController();
  bool _busy = false;
  bool _exporting = false;
  String? _message;
  bool _messageIsError = false;
  String? _exportPath;

  // Multi-file batch import state.
  bool _importing = false;
  bool _cancelRequested = false;
  int _batchDone = 0;
  int _batchTotal = 0;
  String? _batchCurrent;
  BatchImportResult? _batchResult;

  Future<void> _runAuth(Future<void> Function() action) async {
    setState(() {
      _busy = true;
      _message = null;
    });
    try {
      await action();
      if (!mounted) return;
      setState(() {
        _message = widget.store.isSignedIn
            ? '已登录：${widget.store.signedInEmail}'
            : '注册请求已提交；若开启邮箱确认，请先查收确认邮件。';
        _messageIsError = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _message = '操作失败：$e';
        _messageIsError = true;
      });
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  void dispose() {
    _emailController.dispose();
    _passwordController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final store = widget.store;
    final supabaseConfigured = SupabaseClientHolder.isAvailable;

    return Scaffold(
      appBar: AppBar(title: const Text('设置')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Text('账号与云端同步', style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 8),
          if (!supabaseConfigured)
            const ListTile(
              leading: Icon(Icons.cloud_off_outlined),
              title: Text('本地模式'),
              subtitle: Text('未配置 SUPABASE_URL / SUPABASE_ANON_KEY，数据仅保存在本机。'),
            )
          else if (store.isSignedIn)
            ListTile(
              leading: const Icon(Icons.cloud_done_outlined),
              title: const Text('已连接 Supabase'),
              subtitle: Text(store.signedInEmail ?? ''),
              trailing: TextButton(
                onPressed: _busy ? null : () => _runAuth(store.signOut),
                child: const Text('退出登录'),
              ),
            )
          else ...[
            TextField(
              controller: _emailController,
              decoration: const InputDecoration(
                labelText: '邮箱',
                prefixIcon: Icon(Icons.email_outlined),
              ),
              keyboardType: TextInputType.emailAddress,
              enabled: !_busy,
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _passwordController,
              decoration: const InputDecoration(
                labelText: '密码',
                prefixIcon: Icon(Icons.lock_outline),
              ),
              obscureText: true,
              enabled: !_busy,
            ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 12,
              children: [
                FilledButton(
                  onPressed: _busy
                      ? null
                      : () => _runAuth(() => store.signIn(
                            _emailController.text.trim(),
                            _passwordController.text,
                          )),
                  child: const Text('登录'),
                ),
                OutlinedButton(
                  onPressed: _busy
                      ? null
                      : () => _runAuth(() => store.signUp(
                            _emailController.text.trim(),
                            _passwordController.text,
                          )),
                  child: const Text('注册'),
                ),
              ],
            ),
            const SizedBox(height: 16),
            Text('或使用第三方登录',
                style: AppTextStyles.bodySm
                    .copyWith(color: AppColors.onSurfaceVariant)),
            const SizedBox(height: 8),
            Wrap(
              spacing: 12,
              children: [
                for (final opt in kOAuthOptions)
                  OutlinedButton(
                    onPressed: _busy
                        ? null
                        : () => _runAuth(
                            () => store.signInWithOAuth(opt.provider)),
                    child: Text('${opt.label} 登录'),
                  ),
              ],
            ),
            const SizedBox(height: 8),
            Text(
              '需在 Supabase 控制台 Authentication → URL Configuration '
              '注册回调地址（默认 pickclip://auth-callback），并在原生工程配置 deep link。',
              style: AppTextStyles.bodySm.copyWith(color: AppColors.onSurfaceVariant),
            ),
          ],
          if (_message != null) ...[
            const SizedBox(height: 12),
            Text(
              _message!,
              style: TextStyle(
                color: _messageIsError ? AppColors.error : AppColors.success,
              ),
            ),
          ],
          if (store.lastSyncError != null) ...[
            const SizedBox(height: 8),
            Text(
              '最近一次同步异常：${store.lastSyncError}',
              style: AppTextStyles.bodySm.copyWith(color: AppColors.onSurfaceVariant),
            ),
          ],
          const SizedBox(height: 24),
          Text('库与分类', style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 8),
          ListTile(
            leading: const Icon(Icons.label_outline),
            title: const Text('标签'),
            onTap: () => context.push('/tags'),
          ),
          ListTile(
            leading: const Icon(Icons.folder_outlined),
            title: const Text('集合'),
            onTap: () => context.push('/collections'),
          ),
          ListTile(
            leading: const Icon(Icons.sync_alt_outlined),
            title: const Text('同步与导入导出'),
            onTap: () => context.push('/sync-export'),
          ),
          const SizedBox(height: 24),
          Text('同步渠道', style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 8),
          for (final channel in SyncChannel.channels) _ChannelTile(channel: channel),
          const Divider(height: 32),
          Text('AI 后端', style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 8),
          DropdownButtonFormField<String>(
            initialValue: store.ai.mode,
            items: const [
              DropdownMenuItem(value: 'cloud', child: Text('云端 API')),
              DropdownMenuItem(value: 'local', child: Text('本地小模型')),
              DropdownMenuItem(value: 'auto', child: Text('自动切换')),
            ],
            onChanged: (value) => setState(() => store.ai.mode = value!),
          ),
          const SizedBox(height: 24),
          Text('导出数据', style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 8),
          Wrap(
            spacing: 12,
            children: [
              FilledButton(
                onPressed: _exporting ? null : () => _export('json'),
                child: const Text('JSON'),
              ),
              FilledButton(
                onPressed: _exporting ? null : () => _export('markdown'),
                child: const Text('Markdown'),
              ),
              FilledButton(
                onPressed: _exporting ? null : () => _export('csv'),
                child: const Text('CSV'),
              ),
              FilledButton(
                onPressed: _exporting ? null : () => _export('html'),
                child: const Text('HTML 存档'),
              ),
              FilledButton(
                onPressed: _exporting ? null : () => _export('pdf'),
                child: const Text('PDF'),
              ),
            ],
          ),
          if (_exportPath != null) ...[
            const SizedBox(height: 12),
            Text('导出路径：$_exportPath',
                style: Theme.of(context).textTheme.bodySmall),
          ],
          const SizedBox(height: 24),
          Text('导入数据', style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 8),
          for (final importer in ExternalImporter.importers)
            _ImporterTile(importer: importer),
          const SizedBox(height: 8),
          Wrap(
            spacing: 12,
            children: [
              FilledButton.tonal(
                onPressed: _busy ? null : _pickAndImportFiles,
                child: const Text('选择书签 / CSV / Markdown 文件'),
              ),
              FilledButton.tonal(
                onPressed: _busy ? null : _pickAndImportFolder,
                child: const Text('递归导入文件夹'),
              ),
              if (_importing)
                TextButton(
                  onPressed: _cancelRequested ? null : _requestCancelImport,
                  child: Text(_cancelRequested ? '正在停止…' : '取消导入'),
                ),
            ],
          ),
          if (_importing) ...[
            const SizedBox(height: 8),
            LinearProgressIndicator(
              value: _batchTotal == 0 ? null : _batchDone / _batchTotal,
            ),
            const SizedBox(height: 4),
            Text(
              '正在导入 $_batchDone / $_batchTotal 个文件'
              '${_batchCurrent == null || _batchCurrent!.isEmpty ? '' : '：$_batchCurrent'}',
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ],
          if (_batchResult != null && _batchResult!.failedFiles > 0) ...[
            const SizedBox(height: 8),
            ImportFailureList(result: _batchResult!),
          ],
          const SizedBox(height: 8),
          Text(
            '支持浏览器书签 HTML、Raindrop / Pinboard JSON、Instapaper / Pinboard CSV、'
            'Markdown / Obsidian 笔记，以及一行一个链接的文本；可一次多选文件，或递归选择文件夹。'
            '文件夹或 front matter 映射为集合，标签映射为标签，跨文件重复网址自动跳过。',
            style: AppTextStyles.bodySm.copyWith(color: AppColors.onSurfaceVariant),
          ),
        ],
      ),
    );
  }

  Future<void> _pickAndImportFiles() {
    return _runImport(() async {
      final files = await FilePicker.pickFiles(
        type: FileType.custom,
        allowedExtensions: ['html', 'htm', 'json', 'csv', 'txt', 'md', 'markdown'],
      );
      return files.map((f) => f.path).whereType<String>().toList();
    });
  }

  Future<void> _pickAndImportFolder() {
    return _runImport(() async {
      final directoryUri = await FilePicker.pickDirectory(
        dialogTitle: '选择包含 Markdown、书签或 CSV 导出文件的文件夹',
      );
      final directory = directoryUri?.toFilePath();
      return directory == null ? <String>[] : [directory];
    });
  }

  Future<void> _runImport(Future<List<String>> Function() pickPaths) async {
    setState(() {
      _busy = true;
      _importing = true;
      _cancelRequested = false;
      _batchDone = 0;
      _batchTotal = 0;
      _batchCurrent = null;
      _batchResult = null;
      _message = null;
    });
    try {
      final paths = await pickPaths();
      if (paths.isEmpty) return;
      final result = await widget.store.importFromFiles(
        paths,
        onProgress: (done, total, current) {
          if (!mounted) return;
          setState(() {
            _batchDone = done;
            _batchTotal = total;
            _batchCurrent = current;
          });
        },
        shouldCancel: () => _cancelRequested,
      );
      if (!mounted) return;
      setState(() {
        _batchResult = result;
        _message = result.cancelled
            ? '已停止导入，已完成 ${result.files.length} 个文件。'
            : '导入完成：新增 ${result.totalAdded} 条，跳过重复 ${result.totalSkipped} 条'
                '（共解析 ${result.totalParsed} 条）。';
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
          _importing = false;
          _batchCurrent = null;
        });
      }
    }
  }

  void _requestCancelImport() {
    setState(() => _cancelRequested = true);
  }

  Future<void> _export(String format) async {
    setState(() {
      _exporting = true;
      _message = null;
    });
    try {
      final file = await widget.store.exporter
          .exportToFile(widget.store.items, format);
      if (!mounted) return;
      setState(() {
        _exportPath = file.path;
        _exporting = false;
      });
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('已导出：${file.path}')));
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _message = '导出失败：$e';
        _messageIsError = true;
        _exporting = false;
      });
    }
  }
}

/// Read-only sync channel row. Blocked channels have no onTap handler: they
/// render the explicit blocker note instead of invoking a missing network
/// client.
class _ChannelTile extends StatelessWidget {
  const _ChannelTile({required this.channel});

  final SyncChannel channel;

  @override
  Widget build(BuildContext context) {
    return ListTile(
      leading: Icon(
        channel.isAvailable
            ? Icons.cloud_done_outlined
            : Icons.cloud_off_outlined,
        color: channel.isAvailable ? null : AppColors.outline,
      ),
      title: Text(channel.label),
      subtitle: Text(
        channel.isAvailable ? channel.description : channel.blocker!,
        style: const TextStyle(fontSize: 12),
      ),
      trailing: Text(
        channel.isAvailable ? '已启用' : '待接入',
        style: AppTextStyles.bodySm.copyWith(color: AppColors.onSurfaceVariant),
      ),
      onTap: null,
    );
  }
}

/// Read-only third-party importer row. Service-backed importers are disabled
/// placeholders with a blocker note; only the local bookmark HTML importer is
/// reachable through the file picker below.
class _ImporterTile extends StatelessWidget {
  const _ImporterTile({required this.importer});

  final ExternalImporter importer;

  @override
  Widget build(BuildContext context) {
    return ListTile(
      leading: Icon(
        importer.isAvailable ? Icons.library_books_outlined : Icons.block_outlined,
        color: importer.isAvailable ? null : AppColors.outline,
      ),
      title: Text(importer.label),
      subtitle: Text(
        importer.isAvailable ? importer.description : importer.blocker!,
        style: const TextStyle(fontSize: 12),
      ),
      trailing: Text(
        importer.isAvailable ? '本地文件' : '待接入',
        style: AppTextStyles.bodySm.copyWith(color: AppColors.onSurfaceVariant),
      ),
      onTap: null,
    );
  }
}
