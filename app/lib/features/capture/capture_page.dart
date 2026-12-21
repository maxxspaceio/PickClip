import 'package:material_ui/material_ui.dart';
import 'package:go_router/go_router.dart';
import '../../core/utils/url_normalizer.dart';
import '../../services/link_preview/link_metadata.dart';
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
  bool _parsing = false;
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
              suffixIcon: _parsing
                  ? const Padding(
                      padding: EdgeInsets.all(12),
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : null,
            ),
            keyboardType: TextInputType.url,
            onChanged: (_) => _onUrlChanged(),
            onSubmitted: (_) => _autoPreview(),
          ),
          if (_status != null) ...[
            const SizedBox(height: 8),
            Text(_status!, style: Theme.of(context).textTheme.bodySmall),
          ],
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
          Row(
            children: [
              Expanded(
                child: OutlinedButton(
                  onPressed: _parsing ? null : _autoPreview,
                  child: Text(_parsing ? '解析中…' : '自动解析链接'),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: FilledButton(
                  onPressed: _saving ? null : _save,
                  child: _saving
                      ? const CircularProgressIndicator()
                      : const Text('保存剪藏'),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
