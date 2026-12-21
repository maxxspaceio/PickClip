import 'package:material_ui/material_ui.dart';
import 'package:go_router/go_router.dart';
import '../../state/clip_store.dart';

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
  String? _urlError;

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

  Future<void> _save() async {
    final url = _url.text.trim();
    if (url.isEmpty) {
      setState(() => _urlError = '请输入网址');
      return;
    }
    setState(() {
      _urlError = null;
      _saving = true;
    });
    await widget.store.capture(
      url: url,
      title: _title.text.trim(),
      content: _content.text.trim().isEmpty ? null : _content.text.trim(),
      siteName: _site.text.trim().isEmpty ? null : _site.text.trim(),
    );
    if (mounted) context.pop();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('剪藏链接')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          TextField(
            controller: _url,
            decoration: InputDecoration(
              labelText: '网址 *',
              hintText: 'https://example.com/article',
              border: const OutlineInputBorder(),
              errorText: _urlError,
            ),
            keyboardType: TextInputType.url,
            onChanged: (_) {
              if (_urlError != null) setState(() => _urlError = null);
            },
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _title,
            decoration: const InputDecoration(
              labelText: '标题（可选）',
              border: OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _site,
            decoration: const InputDecoration(
              labelText: '站点名称（可选）',
              border: OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _content,
            minLines: 4,
            maxLines: 10,
            decoration: const InputDecoration(
              labelText: '正文 / 备注（可选）',
              border: OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: 20),
          FilledButton(
            onPressed: _saving ? null : _save,
            child: _saving
                ? const CircularProgressIndicator()
                : const Text('保存剪藏'),
          ),
        ],
      ),
    );
  }
}
