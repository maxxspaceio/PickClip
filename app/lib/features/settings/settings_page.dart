import 'package:flutter/material.dart';
import '../../data/remote/supabase_client.dart';
import '../../state/clip_store.dart';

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
  String? _message;
  bool _messageIsError = false;
  String? _exportPath;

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
          ],
          if (_message != null) ...[
            const SizedBox(height: 12),
            Text(
              _message!,
              style: TextStyle(
                color: _messageIsError ? Colors.red : Colors.green,
              ),
            ),
          ],
          if (store.lastSyncError != null) ...[
            const SizedBox(height: 8),
            Text(
              '最近一次同步异常：${store.lastSyncError}',
              style: const TextStyle(color: Colors.grey, fontSize: 12),
            ),
          ],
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
                onPressed: () => _export('json'),
                child: const Text('JSON'),
              ),
              FilledButton(
                onPressed: () => _export('markdown'),
                child: const Text('Markdown'),
              ),
              FilledButton(
                onPressed: () => _export('csv'),
                child: const Text('CSV'),
              ),
            ],
          ),
          if (_exportPath != null) ...[
            const SizedBox(height: 12),
            Text('导出路径：$_exportPath',
                style: Theme.of(context).textTheme.bodySmall),
          ],
          const SizedBox(height: 24),
          const Text(
            '导入：浏览器书签 HTML、链接列表 / CSV 可通过 Importer 解析；'
            '文件选择器将在接入 file_picker 后开放。',
            style: TextStyle(color: Colors.grey),
          ),
        ],
      ),
    );
  }

  Future<void> _export(String format) async {
    final file = await widget.store.exporter
        .exportToFile(widget.store.items, format);
    if (!mounted) return;
    setState(() => _exportPath = file.path);
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text('已导出：${file.path}')));
  }
}
