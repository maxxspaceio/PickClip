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
  String? _exportPath;

  Future<void> _export(String format) async {
    final file = await widget.store.exporter
        .exportToFile(widget.store.items, format);
    if (!mounted) return;
    setState(() => _exportPath = file.path);
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text('已导出：${file.path}')));
  }

  @override
  Widget build(BuildContext context) {
    final store = widget.store;
    return Scaffold(
      appBar: AppBar(title: const Text('设置')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          ListTile(
            leading: const Icon(Icons.cloud_outlined),
            title: const Text('云端同步'),
            subtitle: Text(SupabaseClientHolder.isAvailable
                ? '已连接 Supabase'
                : '本地模式（未配置 Supabase 环境变量）'),
          ),
          const Divider(),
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
              FilledButton(onPressed: () => _export('json'), child: const Text('JSON')),
              FilledButton(onPressed: () => _export('markdown'), child: const Text('Markdown')),
              FilledButton(onPressed: () => _export('csv'), child: const Text('CSV')),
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
}
