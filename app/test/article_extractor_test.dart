import 'package:flutter_test/flutter_test.dart';
import 'package:pickclip/services/link_preview/article_extractor.dart';
import 'package:pickclip/services/link_preview/link_metadata.dart';

void main() {
  const extractor = ArticleExtractor();

  group('ArticleExtractor selectors', () {
    test('prefers a matched id selector over larger chrome containers', () {
      const html = '''
      <html><body>
        <div id="js_profile_qrcode">公众号二维码 关注我们</div>
        <div id="js_content">
          <section>
            <p>微信正文第一段，这是用于验证选择器优先的足够长的中文内容。</p>
          </section>
          <p>第二段微信正文，包含标点符号，确保提取的是 js_content 容器。</p>
        </div>
        <div id="js_tags">标签 阅读原文 分享</div>
      </body></html>
      ''';
      final region = extractor.extract(
        html,
        preferredSelectors: const ['#js_content'],
      );
      expect(region, isNotNull);
      expect(region, contains('微信正文第一段'));
      expect(region, contains('js_content 容器'));
      expect(region, isNot(contains('二维码')));
      expect(region, isNot(contains('阅读原文')));
    });

    test('tries comma selector groups in order and skips empty matches', () {
      const html = '''
      <div class="video-info-container">
        <h1>视频标题</h1>
        <div id="view_report"></div>
        <div class="desc-info-text">
          这是哔哩哔哩视频简介正文，包含足够多的文字，用于验证逗号选择器会跳过空的 report 节点并命中简介。
        </div>
        <div class="recommend">相关推荐 其它视频标题与链接</div>
      </div>
      ''';
      final region = extractor.extract(
        html,
        preferredSelectors: const [
          '#view_report, .article-content, .desc-info-text',
        ],
      );
      expect(region, contains('哔哩哔哩视频简介正文'));
      expect(region, isNot(contains('相关推荐')));
    });

    test('supports attribute and descendant selectors', () {
      const html = '''
      <article lang="zh">
        <p data-testid="tweetText">属性选择器命中的正文内容，需要足够长的文字才能稳定提取。</p>
      </article>
      ''';
      final byAttr = extractor.extract(
        html,
        preferredSelectors: const ['article[lang]'],
      );
      expect(byAttr, contains('属性选择器命中'));

      final byDescendant = extractor.extract(
        html,
        preferredSelectors: const ['article p'],
      );
      expect(byDescendant, contains('属性选择器命中'));
    });

    test('falls back to density when the selector node is empty', () {
      const html = '''
      <div id="js_content"></div>
      <div class="post-body">
        <p>这是没有站点选择器命中时的通用正文第一段，包含足够多的连续中文文字与标点符号，用于在密度评分中建立明显的长度优势，从而选中真正的文章容器。</p>
        <p>第二段正文继续展开论证，提供更多段落数量、逗号句号等标点信号以及链接密度的对照，确保密度算法能够稳定地选中该正文容器而不是外层页面框架。</p>
        <p>第三段给出结论与后续影响，进一步增加可见字符数量，使整体文本长度明确超过最小阈值，避免被误判为只有一句话的短摘要卡片或导航区域。</p>
      </div>
      ''';
      final region = extractor.extract(
        html,
        preferredSelectors: const ['#js_content'],
      );
      expect(region, contains('通用正文第一段'));
    });

    test('returns null for empty or dropped-only markup', () {
      expect(extractor.extract(''), isNull);
      const navOnly = '<html><body><nav>首页 关于 联系我们</nav></body></html>';
      expect(extractor.extract(navOnly), isNull);
    });
  });

  group('ArticleExtractor density', () {
    test('chooses the long article column over a short teaser article', () {
      const html = '''
      <html><body>
        <article class="teaser">
          <p>短摘要卡片，只有一句话。</p>
        </article>
        <div class="post-body">
          <p>这是真正的正文第一段，包含大量连续的中文句子，描述了事件的背景、起因与关键细节，足以通过文本密度阈值。</p>
          <p>第二段正文继续展开论证，提供更多段落、标点与可见字符，使该容器的评分显著高于顶部的推荐卡片。</p>
          <p>第三段给出结论与后续影响，确保密度提取选中的是正文列而不是外层页面框架或短摘要。</p>
        </div>
      </body></html>
      ''';
      final region = extractor.extractByDensity(html);
      expect(region, isNotNull);
      expect(region, contains('真正的正文第一段'));
      expect(region, contains('第三段给出结论'));
      expect(region, isNot(contains('短摘要卡片')));
    });

    test('returns null when text is below the density threshold', () {
      const html = '<div class="note"><p>很短的一句话。</p></div>';
      expect(extractor.extractByDensity(html), isNull);
    });
  });

  group('LinkMetadata wiring', () {
    test('uses the wechat adapter body selector end to end', () {
      const html = '''
      <html><head>
        <meta property="og:title" content="微信文章标题">
      </head><body>
        <div id="js_profile_qrcode">公众号二维码</div>
        <div id="js_content">
          <p>微信公众号正文内容，用于验证端到端提取与实体解码。</p>
        </div>
      </body></html>
      ''';
      final meta = LinkMetadata.parseHtml(
        html,
        baseUrl: 'https://mp.weixin.qq.com/s/abc123',
      );
      expect(meta.platform, 'wechat-mp');
      expect(meta.content, contains('微信公众号正文内容'));
      expect(meta.content, isNot(contains('二维码')));
    });

    test('uses the bilibili adapter body selector end to end', () {
      const html = '''
      <html><body>
        <div class="desc-info-text">哔哩哔哩视频简介，包含足够多的文字内容用于端到端验证选择器。</div>
        <div class="recommend">相关推荐内容</div>
      </body></html>
      ''';
      final meta = LinkMetadata.parseHtml(
        html,
        baseUrl: 'https://www.bilibili.com/read/cv123',
      );
      expect(meta.platform, 'bilibili');
      expect(meta.content, contains('哔哩哔哩视频简介'));
      expect(meta.content, isNot(contains('相关推荐内容')));
    });

    test('empty adapter selector falls through to structural extraction', () {
      const html = '''
      <html><body>
        <div id="js_content"></div>
        <p>简短的登录提示文本，仍按既有短文本规则保留。</p>
      </body></html>
      ''';
      final meta = LinkMetadata.parseHtml(
        html,
        baseUrl: 'https://mp.weixin.qq.com/s/locked',
      );
      // The empty #js_content must not short-circuit extraction; the
      // structural fallback keeps whatever visible text exists. True
      // login-wall detection (distinguishing a prompt from an article) is
      // out of scope and is not claimed here.
      expect(meta.content, contains('简短的登录提示文本'));
    });

    test('wires wechat author and date selectors and overrides meta', () {
      const html = '''
      <html><head>
        <meta property="article:author" content="元数据里的旧作者">
      </head><body>
        <div id="js_name"> 示例公众号 </div>
        <div id="publish_time">2026-12-01 08:30</div>
        <div id="js_content"><p>正文内容，用于确认选择器字段提取不影响正文路径。</p></div>
      </body></html>
      ''';
      final meta = LinkMetadata.parseHtml(
        html,
        baseUrl: 'https://mp.weixin.qq.com/s/abc',
      );
      expect(meta.platform, 'wechat-mp');
      expect(meta.author, '示例公众号');
      expect(meta.publishedAt, contains('2026-12-01'));
    });

    test('wires bilibili author and date selectors', () {
      const html = '''
      <html><body>
        <div class="up-name">某个UP主</div>
        <span class="pubdate-ip-text">2026-11-30 20:00</span>
        <div class="desc-info-text">视频简介正文，包含足够多的文字用于正文选择器。</div>
      </body></html>
      ''';
      final meta = LinkMetadata.parseHtml(
        html,
        baseUrl: 'https://www.bilibili.com/read/cv123',
      );
      expect(meta.platform, 'bilibili');
      expect(meta.author, '某个UP主');
      expect(meta.publishedAt, contains('2026-11-30'));
    });

    test('empty author selector falls back to meta author', () {
      const html = '''
      <html><head>
        <meta property="article:author" content="元数据作者">
      </head><body>
        <div id="js_name"></div>
        <div id="js_content"><p>正文内容，用于验证空选择器不会覆盖已有元数据作者。</p></div>
      </body></html>
      ''';
      final meta = LinkMetadata.parseHtml(
        html,
        baseUrl: 'https://mp.weixin.qq.com/s/empty-author',
      );
      expect(meta.author, '元数据作者');
    });
  });

  group('ArticleExtractor single-field selector', () {
    test('returns null for empty or unsupported selectors', () {
      const html = '<div class="a">有文字内容的节点</div>';
      expect(extractor.extractBySelector(html, ''), isNull);
      expect(extractor.extractBySelector(html, ':first-child'), isNull);
      expect(extractor.extractBySelector(html, '.missing'), isNull);
    });

    test('returns inner html of a nested selector node', () {
      const html = '<div class="author"><span>作者</span><a>主页</a></div>';
      final raw = extractor.extractBySelector(html, '.author');
      expect(raw, isNotNull);
      expect(raw, contains('作者'));
      expect(raw, contains('主页'));
    });
  });
}
