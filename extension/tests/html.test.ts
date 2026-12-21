import { test } from 'node:test';
import assert from 'node:assert/strict';
import { parseHtmlPreview } from '../src/html';

const fixture = `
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
`;

test('parseHtmlPreview reads Open Graph metadata and article text', () => {
  const preview = parseHtmlPreview(fixture, 'https://example.com/post/1');

  assert.equal(preview.title, 'OG 文章标题');
  assert.equal(preview.siteName, '示例站点');
  assert.equal(preview.author, '张三');
  assert.equal(preview.description, '这是页面摘要描述');
  assert.equal(preview.publishedAt, '2026-12-01T08:30:00Z');
  assert.equal(preview.favicon, 'https://example.com/favicon.ico');

  assert.ok(preview.content.includes('这是第一段足够长的正文内容'));
  assert.ok(preview.content.includes('第二段正文'));
  assert.ok(!preview.content.includes('导航菜单'));
  assert.ok(!preview.content.includes('should be dropped'));
  assert.ok(!preview.content.includes('.nav'));
  assert.ok(preview.content.includes('& 引号 "示例"'));

  assert.ok(preview.wordCount > 0);
  assert.ok(preview.readingMinutes >= 1);
});

test('parseHtmlPreview falls back to title tag and host site name', () => {
  const html = `
  <html>
    <head><title>裸标题页面</title>
    <meta name="description" content="只有描述的页面">
    </head>
    <body><p>一段简短但存在的正文文字内容。</p></body>
  </html>
  `;
  const preview = parseHtmlPreview(html, 'https://www.example.com/notes/9');

  assert.equal(preview.title, '裸标题页面');
  assert.equal(preview.siteName, 'example.com');
  assert.equal(preview.description, '只有描述的页面');
  assert.ok(preview.content.length > 0);
});

test('parseHtmlPreview handles empty HTML without throwing', () => {
  const preview = parseHtmlPreview('', 'https://example.com');
  assert.equal(preview.title, '');
  assert.equal(preview.content, '');
  assert.equal(preview.wordCount, 0);
});
