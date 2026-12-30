/// Offline fixture-driven tests for the link-preview parser.
///
/// Every site fixture lives under `test/fixtures/link_preview/<slug>.html`;
/// no test performs a real network request. Login-walled social pages only
/// expose title + meta to an unauthenticated fetch, so their cases assert the
/// metadata fields and that no article body paragraph was fabricated.
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:pickclip/core/utils/url_normalizer.dart';
import 'package:pickclip/services/link_preview/link_metadata.dart';
import 'package:pickclip/services/link_preview/site_adapters.dart';

class _FixtureCase {
  const _FixtureCase({
    required this.slug,
    required this.baseUrl,
    required this.platform,
    required this.title,
    required this.siteName,
    required this.author,
    required this.description,
    required this.publishedAt,
    required this.favicon,
    required this.expectsBody,
    this.bodySnippet,
  });

  final String slug;
  final String baseUrl;
  final String? platform;
  final String title;
  final String siteName;
  final String? author;
  final String? description;
  final String? publishedAt;
  final String favicon;
  final bool expectsBody;
  final String? bodySnippet;
}

const _cases = <_FixtureCase>[
  _FixtureCase(
    slug: 'wechat-mp',
    baseUrl: 'https://mp.weixin.qq.com/s/abc123?utm_source=share#section',
    platform: 'wechat-mp',
    title: '微信公众号文章标题示例',
    siteName: '微信公众号',
    author: '公众号小编',
    description: '这是一篇微信公众号文章的摘要描述，介绍剪藏工具的使用场景。',
    publishedAt: '2026-12-10T09:15:00+08:00',
    favicon: 'https://mp.weixin.qq.com/wx_favicon.ico',
    expectsBody: true,
    bodySnippet: '微信公众号文章通常以图文消息形式发布',
  ),
  _FixtureCase(
    slug: 'csdn',
    baseUrl: 'https://blog.csdn.net/name/article/details/123?utm_medium=wx',
    platform: 'csdn',
    title: 'Flutter 状态管理入门实践',
    siteName: 'CSDN博客',
    author: '码农阿陈',
    description: '一篇讲解 Flutter 中常见状态管理方案的实践笔记，覆盖 Provider、Riverpod 与轻量自管状态。',
    publishedAt: '2026-12-08T14:20:00Z',
    favicon: 'https://blog.csdn.net/favicon.ico',
    expectsBody: true,
    bodySnippet: '状态管理是 Flutter 应用开发的核心议题之一',
  ),
  _FixtureCase(
    slug: '51cto',
    baseUrl: 'https://blog.51cto.com/user/12345',
    platform: '51cto',
    title: '云原生容器编排实践笔记',
    siteName: '51CTO博客',
    author: '运维老周',
    description: '记录 Kubernetes 集群日常运维中的资源调度、滚动更新与故障排查要点。',
    publishedAt: '2026-12-05T08:40:00Z',
    favicon: 'https://blog.51cto.com/favicon.png',
    expectsBody: true,
    bodySnippet: '容器编排解决的是多容器在集群环境中的调度',
  ),
  _FixtureCase(
    slug: '51blog',
    baseUrl: 'https://blog.51blog.net/notes/7',
    platform: '51blog',
    title: '个人博客：阅读与编程随笔',
    siteName: '51博客',
    author: '随笔作者',
    description: '独立开发者记录的读书笔记、编程练习与日常思考合集。',
    publishedAt: '2026-11-28T20:10:00+08:00',
    favicon: 'https://blog.51blog.net/favicon.ico',
    expectsBody: true,
    bodySnippet: '读书和写代码在某种程度上很像',
  ),
  // Login-wall sample: only title + meta are available offline; the body DOM
  // requires a logged-in session, so no article paragraph may be claimed.
  _FixtureCase(
    slug: 'zhihu',
    baseUrl: 'https://www.zhihu.com/question/123/answer/456',
    platform: 'zhihu',
    title: '有哪些提升写作效率的工具？',
    siteName: '知乎',
    author: '知乎答主',
    description: '讨论写作辅助工具、笔记整理方法与专注环境搭建的相关回答汇总。',
    publishedAt: '2026-12-12T11:00:00+08:00',
    favicon: 'https://static.zhihu.com/favicon.ico',
    expectsBody: false,
  ),
  _FixtureCase(
    slug: 'xiaohongshu',
    baseUrl: 'https://www.xiaohongshu.com/explore/abc',
    platform: 'xiaohongshu',
    title: '周末城市漫步路线分享',
    siteName: '小红书',
    author: '笔记博主',
    description: '一条适合周末半天步行的城市路线，途经老街、咖啡馆与河畔步道。',
    publishedAt: '2026-12-11T16:30:00+08:00',
    favicon: 'https://www.xiaohongshu.com/favicon.ico',
    expectsBody: false,
  ),
  _FixtureCase(
    slug: 'twitter-x',
    baseUrl: 'https://x.com/dev_account/status/123',
    platform: 'twitter-x',
    title: 'Release notes: link preview improvements',
    siteName: 'X',
    author: '@dev_account',
    description: 'Changelog entry describing offline metadata parsing and favicon resolution tweaks.',
    publishedAt: '2026-12-09T07:25:00Z',
    favicon: 'https://x.com/favicon.ico',
    expectsBody: false,
  ),
  _FixtureCase(
    slug: 'weibo',
    baseUrl: 'https://m.weibo.cn/detail/67890',
    platform: 'weibo',
    title: '今日科技快讯汇总',
    siteName: '微博',
    author: '资讯小编',
    description: '汇总当天几条值得关注的科技行业动态与产品更新消息。',
    publishedAt: '2026-12-07T12:00:00+08:00',
    favicon: 'https://m.weibo.cn/favicon.ico',
    expectsBody: false,
  ),
  _FixtureCase(
    slug: 'bilibili',
    baseUrl: 'https://www.bilibili.com/read/c123',
    platform: 'bilibili',
    title: '【技术分享】多端剪藏工具架构复盘',
    siteName: '哔哩哔哩',
    author: 'UP主架构师',
    description: '视频复盘桌面、移动端与浏览器扩展三端共享的本地存储、增量同步与离线队列设计。',
    publishedAt: '2026-12-06T19:45:00+08:00',
    favicon: 'https://www.bilibili.com/favicon.ico',
    expectsBody: true,
    bodySnippet: '视频从需求拆解开始',
  ),
  _FixtureCase(
    slug: 'youtube',
    baseUrl: 'https://youtu.be/abc',
    platform: 'youtube',
    title: 'Offline HTML Parsing for Link Previews',
    siteName: 'YouTube',
    author: 'Channel Maintainer',
    description: 'Walkthrough of regex-based metadata extraction, favicon resolution and JSON-LD fallback without a DOM.',
    publishedAt: '2026-12-04T13:10:00Z',
    favicon: 'https://www.youtube.com/favicon.ico',
    expectsBody: true,
    bodySnippet: 'parser treats the fetched markup as an immutable string',
  ),
  _FixtureCase(
    slug: 'juejin',
    baseUrl: 'https://juejin.cn/post/123456',
    platform: 'juejin',
    title: '前端性能优化清单：渲染、网络与缓存',
    siteName: '掘金',
    author: '前端小松',
    description: '从首屏渲染、资源加载策略到浏览器缓存，梳理一份可逐项核对的性能优化清单。',
    publishedAt: '2026-12-03T09:50:00+08:00',
    favicon: 'https://juejin.cn/favicon.ico',
    expectsBody: true,
    bodySnippet: '渲染优化关注关键路径',
  ),
  _FixtureCase(
    slug: 'jianshu',
    baseUrl: 'https://www.jianshu.com/p/abcd',
    platform: 'jianshu',
    title: '写代码之外：关于长期主义的几点思考',
    siteName: '简书',
    author: '简书作者林一',
    description: '随笔讨论技术成长节奏、写作记录习惯与在不确定性中保持稳定输出的方法。',
    publishedAt: '2026-12-02T22:05:00+08:00',
    favicon: 'https://www.jianshu.com/favicon.ico',
    expectsBody: true,
    bodySnippet: '长期主义不是设定一个宏大目标',
  ),
  // Generic heuristic samples: no adapter matches; og/meta + article/main
  // heuristics must still populate the fields.
  _FixtureCase(
    slug: 'generic-blog',
    baseUrl: 'https://blog.example.dev/notes/static-site?ref=r#top',
    platform: null,
    title: '静态博客搭建手记：从 Markdown 到部署上线',
    siteName: '个人手记',
    author: '站主本人',
    description: '记录使用静态站点生成器写博客、配置目录结构与发布到对象存储的全过程。',
    publishedAt: '2026-11-30T10:00:00+08:00',
    favicon: 'https://blog.example.dev/assets/favicon.svg',
    expectsBody: true,
    bodySnippet: 'Markdown 写作配合静态生成器',
  ),
  _FixtureCase(
    slug: 'news-site',
    baseUrl: 'https://news.example.org/tech/weekly-open-source',
    platform: null,
    title: '科技周观察：开源协作模式持续演进',
    siteName: '城市新闻门户',
    author: '新闻记者小林',
    description: '本周盘点开源社区治理、依赖供应链安全与贡献者流程变化等几则行业动态。',
    publishedAt: '2026-11-29T17:20:00+08:00',
    favicon: 'https://news.example.org/favicon.ico',
    expectsBody: true,
    bodySnippet: '开源项目维护者数量增长',
  ),
  _FixtureCase(
    slug: 'docs-site',
    baseUrl: 'https://docs.example.org/guide/link-preview',
    platform: null,
    title: 'Link Preview Parser Guide',
    siteName: 'Project Documentation',
    author: null,
    description: 'Reference for metadata extraction rules, supported meta tags, favicon resolution and known parsing limitations.',
    publishedAt: '2026-11-27T08:00:00Z',
    favicon: 'https://docs.example.org/docs/favicon.png',
    expectsBody: true,
    bodySnippet: 'parser reads Open Graph',
  ),
];

String _loadFixture(String slug) {
  final file = File('test/fixtures/link_preview/$slug.html');
  return file.readAsStringSync();
}

void main() {
  group('registered site fixtures parse metadata and adapter id', () {
    for (final caseData in _cases) {
      test('${caseData.slug} matches expected metadata', () {
        final meta = LinkMetadata.parseHtml(
          _loadFixture(caseData.slug),
          baseUrl: caseData.baseUrl,
        );

        expect(meta.platform, caseData.platform, reason: caseData.baseUrl);
        expect(meta.title, caseData.title);
        expect(meta.siteName, caseData.siteName);
        expect(meta.author, caseData.author);
        expect(meta.description, caseData.description);
        expect(meta.publishedAt, caseData.publishedAt);
        expect(meta.favicon, caseData.favicon);

        if (caseData.expectsBody) {
          expect(meta.hasContent, isTrue, reason: 'body should be extracted');
          expect(meta.wordCount, greaterThan(0));
          final snippet = caseData.bodySnippet;
          if (snippet != null) {
            expect(meta.content, contains(snippet));
          }
        } else {
          // Login wall: only meta/title survive; no article paragraph may be
          // fabricated into the extracted content.
          expect(meta.content ?? '', isNot(contains('第一段正文')));
          expect(meta.wordCount, lessThan(120));
        }
      });
    }
  });

  test('adapter match agrees with parser platform field', () {
    for (final caseData in _cases) {
      expect(matchSiteAdapter(caseData.baseUrl)?.id, caseData.platform);
    }
  });

  test('canonicalize strips tracking parameters and fragment but keeps host', () {
    final url =
        'https://mp.weixin.qq.com/s/abc123?utm_source=share&utm_medium=wx&id=9#section';
    final canonical = UrlNormalizer.canonicalize(url);
    expect(canonical, contains('mp.weixin.qq.com'));
    expect(canonical, isNot(contains('utm_source')));
    expect(canonical, isNot(contains('utm_medium')));
    expect(canonical, isNot(contains('#')));
    expect(canonical, contains('id=9'));
  });

  test('missing og metadata falls back to title tag and host-derived site name', () {
    const html = '''
    <html>
      <head>
        <title>裸标题与描述页面</title>
        <meta name="description" content="页面只提供普通 meta 描述，没有 Open Graph 标签。">
      </head>
      <body>
        <main><p>正文段落足够长，用来验证 main 容器被通用启发式选中并提取出来。</p></main>
      </body>
    </html>
    ''';
    final meta = LinkMetadata.parseHtml(html, baseUrl: 'https://blog.example.net/note/1');

    expect(meta.title, '裸标题与描述页面');
    expect(meta.siteName, 'blog.example.net');
    expect(meta.description, '页面只提供普通 meta 描述，没有 Open Graph 标签。');
    expect(meta.author, isNull);
    expect(meta.publishedAt, isNull);
    expect(meta.platform, isNull);
    expect(meta.hasContent, isTrue);
  });

  test('single-quoted attributes and extra whitespace parse correctly', () {
    const html = '''
    <html>
      <head>
        <meta charset = "utf-8">
        <title>单引号属性页面</title>
        <meta property = 'og:title' content = '单引号 OG 标题'>
        <meta property = 'og:site_name' content = '单引号站点'>
        <meta name = 'author' content = '单引号作者'>
        <meta property = 'og:description' content = '单引号描述文字'>
        <meta property = 'article:published_time' content = '2026-12-01T08:00:00Z'>
        <link rel = 'icon' href = '/icon.png'>
      </head>
      <body><article><p>正文段落内容，长度足够被提取为页面主体文字。</p></article></body>
    </html>
    ''';
    final meta = LinkMetadata.parseHtml(html, baseUrl: 'https://blog.example.org/post/2?x=1#y');

    expect(meta.title, '单引号 OG 标题');
    expect(meta.siteName, '单引号站点');
    expect(meta.author, '单引号作者');
    expect(meta.description, '单引号描述文字');
    expect(meta.publishedAt, '2026-12-01T08:00:00Z');
    expect(meta.favicon, 'https://blog.example.org/icon.png');
    expect(meta.hasContent, isTrue);
  });

  test('JSON-LD supplies author, date, headline and description fallback', () {
    const html = '''
    <html>
      <head>
        <meta charset="utf-8">
        <title>JSON-LD 兜底页面标题</title>
        <link rel="icon" href="/ld-icon.svg">
        <script type="application/ld+json">
        {
          "@context": "https://schema.org",
          "@type": "Article",
          "headline": "JSON-LD 标题兜底",
          "description": "JSON-LD 描述作为 meta 缺失时的兜底来源。",
          "author": { "@type": "Person", "name": "LD 作者" },
          "datePublished": "2026-12-18T03:30:00Z"
        }
        </script>
      </head>
      <body><article><p>文章正文段落，用于确认 JSON-LD 兜底不影响正文提取流程。</p></article></body>
    </html>
    ''';
    final meta = LinkMetadata.parseHtml(html, baseUrl: 'https://blog.example.io/ld/4');

    expect(meta.title, 'JSON-LD 标题兜底');
    expect(meta.author, 'LD 作者');
    expect(meta.description, 'JSON-LD 描述作为 meta 缺失时的兜底来源。');
    expect(meta.publishedAt, '2026-12-18T03:30:00Z');
    expect(meta.favicon, 'https://blog.example.io/ld-icon.svg');
    expect(meta.hasContent, isTrue);
  });

  test('JSON-LD @graph array and array author/headline/description parse', () {
    const html = '''
    <html>
      <head>
        <meta charset="utf-8">
        <title>@graph 兜底页面标题</title>
        <link rel="icon" href="/graph-icon.svg">
        <script type="application/ld+json">
        {
          "@context": "https://schema.org",
          "@graph": [
            {
              "@type": "WebSite",
              "name": "示例站点"
            },
            {
              "@type": "Article",
              "headline": ["@graph 文章标题"],
              "description": ["@graph 数组描述作为普通文章的兜底来源。"],
              "author": [
                { "@type": "Person", "name": "第一作者" },
                { "@type": "Organization", "name": "编辑组" }
              ],
              "datePublished": ["2026-12-19T05:10:00Z"]
            }
          ]
        }
        </script>
      </head>
      <body><article><p>文章正文段落，用于确认 @graph 兜底不影响正文提取流程。</p></article></body>
    </html>
    ''';
    final meta = LinkMetadata.parseHtml(html, baseUrl: 'https://blog.example.org/graph/7');

    expect(meta.title, '@graph 文章标题');
    expect(meta.author, '第一作者');
    expect(meta.description, '@graph 数组描述作为普通文章的兜底来源。');
    expect(meta.publishedAt, '2026-12-19T05:10:00Z');
    expect(meta.favicon, 'https://blog.example.org/graph-icon.svg');
    expect(meta.hasContent, isTrue);
  });

  test('microdata itemprop tags supply author, date, title and description fallback', () {
    const html = '''
    <html>
      <head>
        <meta charset="utf-8">
        <title>微数据兜底页面标题</title>
        <meta itemprop="headline" content="itemprop 标题兜底">
        <meta itemprop="author" content="微数据作者">
        <meta itemprop="description" content="itemprop 描述作为缺少 og 标签时的兜底。">
        <meta itemprop="datePublished" content="2026-12-20T09:00:00Z">
        <link rel="icon" href="/itemprop-icon.png">
      </head>
      <body><article><p>普通文章正文段落，没有 Open Graph，仅靠 microdata 暴露元数据。</p></article></body>
    </html>
    ''';
    final meta = LinkMetadata.parseHtml(html, baseUrl: 'https://news.example.net/itemprop/3');

    expect(meta.title, 'itemprop 标题兜底');
    expect(meta.author, '微数据作者');
    expect(meta.description, 'itemprop 描述作为缺少 og 标签时的兜底。');
    expect(meta.publishedAt, '2026-12-20T09:00:00Z');
    expect(meta.favicon, 'https://news.example.net/itemprop-icon.png');
    expect(meta.hasContent, isTrue);
  });

  test('malformed or empty HTML returns null-ish metadata without throwing', () {
    final empty = LinkMetadata.parseHtml('', baseUrl: 'https://example.com');
    expect(empty.title, isEmpty);
    expect(empty.author, isNull);
    expect(empty.description, isNull);
    expect(empty.publishedAt, isNull);
    expect(empty.favicon, isNull);
    expect(empty.hasContent, isFalse);
    expect(empty.wordCount, 0);

    final broken = LinkMetadata.parseHtml(
      '<html><head><title>未闭合的标题',
      baseUrl: 'https://example.com/broken',
    );
    // Unclosed `<title>` has no closing tag, so the tag regex yields nothing;
    // the important guarantee is that parsing does not throw on broken markup.
    expect(broken.title, anyOf(isEmpty, contains('未闭合的标题')));
    expect(broken.wordCount, lessThan(50));
  });

  test('empty author and description meta resolve to null rather than blank strings', () {
    const html = '''
    <html>
      <head>
        <title>空字段页面</title>
        <meta property="article:author" content="">
        <meta name="author" content="   ">
        <meta property="og:description" content="">
      </head>
      <body><p>短正文。</p></body>
    </html>
    ''';
    final meta = LinkMetadata.parseHtml(html, baseUrl: 'https://example.com/blank');
    expect(meta.author, isNull);
    expect(meta.description, isNull);
    expect(meta.title, '空字段页面');
  });

  test('favicon resolves against a base URL carrying query string and anchor', () {
    const html = '''
    <html><head>
      <link rel="icon" href="/assets/site.ico">
    </head><body><p>正文内容足够长，验证 favicon 相对路径解析不受 query 与锚点影响。</p></body></html>
    ''';
    final meta = LinkMetadata.parseHtml(
      html,
      baseUrl: 'https://docs.example.com/guide?tab=preview#favicon',
    );
    expect(meta.favicon, 'https://docs.example.com/assets/site.ico');
  });
}
