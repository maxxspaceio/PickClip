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

test('parseHtmlPreview falls back to JSON-LD author, date, headline and description', () => {
  const html = `
  <html><head>
    <meta charset="utf-8">
    <title>JSON-LD fallback page</title>
    <link rel="icon" href="/ld-icon.svg">
    <script type="application/ld+json">
    {
      "@context": "https://schema.org",
      "@type": "Article",
      "headline": "JSON-LD headline fallback",
      "description": "JSON-LD description when meta tags are absent.",
      "author": { "@type": "Person", "name": "LD Author" },
      "datePublished": "2026-12-18T03:30:00Z"
    }
    </script>
  </head>
  <body><article><p>Body paragraph long enough to be picked as the main text region.</p></article></body>
  </html>
  `;
  const preview = parseHtmlPreview(html, 'https://blog.example.io/ld/4');
  assert.equal(preview.title, 'JSON-LD headline fallback');
  assert.equal(preview.author, 'LD Author');
  assert.equal(preview.description, 'JSON-LD description when meta tags are absent.');
  assert.equal(preview.publishedAt, '2026-12-18T03:30:00Z');
  assert.equal(preview.favicon, 'https://blog.example.io/ld-icon.svg');
  assert.ok(preview.content.includes('Body paragraph'));
});

test('parseHtmlPreview parses single-quoted meta attributes with extra whitespace', () => {
  const html = `
  <html><head>
    <meta property = 'og:title' content = 'Single-quote OG title'>
    <meta property = 'og:site_name' content = 'Single-quote site'>
    <meta name = 'author' content = 'Single-quote author'>
    <meta property = 'og:description' content = 'Single-quote description'>
    <meta property = 'article:published_time' content = '2026-12-01T08:00:00Z'>
    <link rel = 'icon' href = '/icon.png'>
  </head>
  <body><article><p>Body paragraph long enough to be selected as main text content.</p></article></body>
  </html>
  `;
  const preview = parseHtmlPreview(html, 'https://blog.example.org/post/2?x=1#y');
  assert.equal(preview.title, 'Single-quote OG title');
  assert.equal(preview.siteName, 'Single-quote site');
  assert.equal(preview.author, 'Single-quote author');
  assert.equal(preview.description, 'Single-quote description');
  assert.equal(preview.publishedAt, '2026-12-01T08:00:00Z');
  assert.equal(preview.favicon, 'https://blog.example.org/icon.png');
});

test('parseHtmlPreview keeps favicon correct when base URL carries query and anchor', () => {
  const html = `
  <html><head><link rel="icon" href="/assets/site.ico"></head>
  <body><p>Body text long enough to verify relative favicon resolution ignores query and anchor.</p></body></html>
  `;
  const preview = parseHtmlPreview(html, 'https://docs.example.com/guide?tab=preview#favicon');
  assert.equal(preview.favicon, 'https://docs.example.com/assets/site.ico');
});

test('parseHtmlPreview leaves empty author and description as blank strings', () => {
  const html = `
  <html><head>
    <title>Blank fields page</title>
    <meta property="article:author" content="">
    <meta property="og:description" content="">
  </head><body><p>Short body text.</p></body></html>
  `;
  const preview = parseHtmlPreview(html, 'https://example.com/blank');
  assert.equal(preview.title, 'Blank fields page');
  assert.equal(preview.author, '');
  assert.equal(preview.description, '');
});

test('parseHtmlPreview ignores malformed JSON-LD blocks without throwing', () => {
  const html = `
  <html><head>
    <meta property="og:title" content="Malformed LD page">
    <script type="application/ld+json">{not valid json,,,}</script>
  </head><body><p>Body text present even when JSON-LD fails to parse.</p></body></html>
  `;
  const preview = parseHtmlPreview(html, 'https://example.com/ld');
  assert.equal(preview.title, 'Malformed LD page');
  assert.ok(preview.content.includes('Body text'));
});

test('parseHtmlPreview parses JSON-LD @graph array and array author/headline', () => {
  const html = `
  <html><head>
    <meta charset="utf-8">
    <title>@graph fallback title</title>
    <link rel="icon" href="/graph-icon.svg">
    <script type="application/ld+json">
    {
      "@context": "https://schema.org",
      "@graph": [
        { "@type": "WebSite", "name": "Example Site" },
        {
          "@type": "Article",
          "headline": ["@graph article headline"],
          "description": ["@graph array description fallback for a plain article."],
          "author": [
            { "@type": "Person", "name": "First Author" },
            { "@type": "Organization", "name": "Editorial Team" }
          ],
          "datePublished": ["2026-12-19T05:10:00Z"]
        }
      ]
    }
    </script>
  </head>
  <body><article><p>Article body paragraph so the main text region is extracted.</p></article></body>
  </html>
  `;
  const preview = parseHtmlPreview(html, 'https://blog.example.org/graph/7');
  assert.equal(preview.title, '@graph article headline');
  assert.equal(preview.author, 'First Author');
  assert.equal(preview.description, '@graph array description fallback for a plain article.');
  assert.equal(preview.publishedAt, '2026-12-19T05:10:00Z');
  assert.equal(preview.favicon, 'https://blog.example.org/graph-icon.svg');
  assert.ok(preview.content.includes('Article body paragraph'));
});

test('parseHtmlPreview falls back to microdata itemprop tags for author, date, title and description', () => {
  const html = `
  <html><head>
    <meta charset="utf-8">
    <title>Microdata fallback title</title>
    <meta itemprop="headline" content="itemprop headline fallback">
    <meta itemprop="author" content="Microdata Author">
    <meta itemprop="description" content="itemprop description when og tags are absent.">
    <meta itemprop="datePublished" content="2026-12-20T09:00:00Z">
    <link rel="icon" href="/itemprop-icon.png">
  </head>
  <body><article><p>Plain article paragraph with no Open Graph, only microdata metadata.</p></article></body>
  </html>
  `;
  const preview = parseHtmlPreview(html, 'https://news.example.net/itemprop/3');
  assert.equal(preview.title, 'itemprop headline fallback');
  assert.equal(preview.author, 'Microdata Author');
  assert.equal(preview.description, 'itemprop description when og tags are absent.');
  assert.equal(preview.publishedAt, '2026-12-20T09:00:00Z');
  assert.equal(preview.favicon, 'https://news.example.net/itemprop-icon.png');
  assert.ok(preview.content.includes('Plain article paragraph'));
});
