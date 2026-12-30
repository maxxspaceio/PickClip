import 'package:flutter_test/flutter_test.dart';
import 'package:pickclip/services/link_preview/link_metadata.dart';

const _fixture = '''
<!doctype html>
<html lang="zh">
<head>
<meta charset="utf-8">
<title>原始标题标签</title>
<meta property="og:title" content="OG 文章标题">
<meta property="og:site_name" content="示例站点">
<meta property="article:author" content="张三">
<meta property="og:description" content="这是页面摘要描述">
<meta property="article:published_time" content="2026-12-01T08:30:00Z">
<link rel="icon" href="/favicon.ico">
<style>.nav { display: none; }</style>
</head>
<body>
<nav>导航菜单 首页 关于我们</nav>
<article>
<h1>正文小标题</h1>
<p>这是第一段足够长的正文内容，用来验证文章区域被正确提取出来。</p>
<p>这是第二段正文，包含实体 &amp; 引号 &quot;示例&quot; 与更多句子。</p>
</article>
<script>console.log('should be dropped from body');</script>
</body>
</html>
''';

void main() {
  test('parses Open Graph metadata and main article text', () {
    final meta = LinkMetadata.parseHtml(
      _fixture,
      baseUrl: 'https://example.com/post/1',
    );

    expect(meta.title, 'OG 文章标题');
    expect(meta.siteName, '示例站点');
    expect(meta.author, '张三');
    expect(meta.description, '这是页面摘要描述');
    expect(meta.publishedAt, '2026-12-01T08:30:00Z');
    expect(meta.favicon, 'https://example.com/favicon.ico');

    expect(meta.content, contains('这是第一段足够长的正文内容'));
    expect(meta.content, contains('第二段正文'));
    // Script, style and navigation are not part of the extracted body.
    expect(meta.content, isNot(contains('导航菜单')));
    expect(meta.content, isNot(contains('should be dropped')));
    expect(meta.content, isNot(contains('.nav')));
    // HTML entities are decoded into plain text.
    expect(meta.content, contains('& 引号 "示例"'));

    expect(meta.wordCount, greaterThan(0));
    expect(meta.readingMinutes, greaterThanOrEqualTo(1));
  });

  test('drops navigation, header, aside and footer from plain body extraction', () {
    const html = '''
    <html>
      <head><title>页面框架测试</title></head>
      <body>
        <header>站点横幅 推广信息</header>
        <nav>导航菜单 首页 关于我们</nav>
        <aside>侧边推荐 相关阅读</aside>
        <p>页面主体段落，保留框架辅助区域之外的正文内容。</p>
        <footer>页脚版权信息 联系方式</footer>
      </body>
    </html>
    ''';
    final meta = LinkMetadata.parseHtml(html, baseUrl: 'https://example.com/frame/2');

    expect(meta.content, contains('页面主体段落'));
    expect(meta.content, isNot(contains('站点横幅')));
    expect(meta.content, isNot(contains('导航菜单')));
    expect(meta.content, isNot(contains('侧边推荐')));
    expect(meta.content, isNot(contains('页脚版权信息')));
  });

  test('falls back to title tag and host-derived site name', () {
    const html = '''
    <html>
      <head><title>裸标题页面</title>
      <meta name="description" content="只有描述的页面">
      </head>
      <body><p>一段简短但存在的正文文字内容。</p></body>
    </html>
    ''';
    final meta = LinkMetadata.parseHtml(
      html,
      baseUrl: 'https://www.example.com/notes/9',
    );

    expect(meta.title, '裸标题页面');
    expect(meta.siteName, 'example.com');
    expect(meta.description, '只有描述的页面');
    expect(meta.hasContent, isTrue);
  });

  test('empty or malformed HTML returns empty metadata without throwing', () {
    final meta = LinkMetadata.parseHtml('', baseUrl: 'https://example.com');
    expect(meta.title, isEmpty);
    expect(meta.hasContent, isFalse);
    expect(meta.wordCount, 0);
  });
}
