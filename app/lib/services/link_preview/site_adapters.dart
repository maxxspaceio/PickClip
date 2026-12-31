/// Site adapter registry for the Flutter client (pure functions, offline-testable).
///
/// Mirrors `extension/src/site_adapters.ts`: each adapter maps a host suffix to
/// a stable platform id, a display label and CSS selectors for the body, author
/// and date. The link-preview parser falls back to generic Open Graph / meta
/// heuristics when no adapter matches.
///
/// Login-walled and JS-rendered social timelines (X, Xiaohongshu, Zhihu …)
/// cannot expose their body without a logged-in DOM snapshot; adapters declare
/// static selectors only and never promise to bypass auth or scrape private
/// data.
library;

import 'article_extractor.dart';

class SiteAdapter {
  const SiteAdapter({
    required this.id,
    required this.label,
    required this.hosts,
    this.bodySelector,
    this.authorSelector,
    this.dateSelector,
  });

  /// Stable identifier stored in `metadata.sourcePlatform`.
  final String id;

  /// Display platform name, used as the site-name fallback.
  final String label;

  /// Lowercase host suffixes (main domain included); www. prefix and subdomains
  /// are matched loosely.
  final List<String> hosts;

  /// Body container selector consumed by [ArticleExtractor]; kept in sync
  /// with the extension registry. A comma list is tried in declared order,
  /// and an empty matching node falls through to density/landmark extraction.
  final String? bodySelector;
  final String? authorSelector;
  final String? dateSelector;
}

const List<SiteAdapter> siteAdapters = [
  SiteAdapter(
    id: 'wechat-mp',
    label: '微信公众号',
    hosts: ['mp.weixin.qq.com'],
    bodySelector: '#js_content',
    authorSelector: '#js_name, .profile_nickname',
    dateSelector: '#publish_time',
  ),
  SiteAdapter(
    id: 'csdn',
    label: 'CSDN',
    hosts: ['blog.csdn.net', 'csdn.net'],
    bodySelector: '#article_content, .article_content, article',
    authorSelector: '.blog-profile-name, .nickname',
    dateSelector: '.time, .article-time',
  ),
  SiteAdapter(
    id: '51cto',
    label: '51CTO',
    hosts: ['51cto.com', 'blog.51cto.com'],
    bodySelector: '.article-content, .article_content, article',
    authorSelector: '.user-name, .nickname',
    dateSelector: '.time, .date',
  ),
  SiteAdapter(
    id: '51blog',
    label: '51博客',
    hosts: ['51blog.net', 'blog.51blog.net'],
    bodySelector: '.article-content, .article_content, article',
    authorSelector: '.author, .nickname',
    dateSelector: '.date, .time',
  ),
  SiteAdapter(
    id: 'zhihu',
    label: '知乎',
    hosts: ['zhihu.com', 'www.zhihu.com'],
    bodySelector: '.Post-RichTextContainer, .RichText-inner, article',
    authorSelector: '.AuthorInfo-name, .UserLink-link',
    dateSelector: '.ContentItem-time, time',
  ),
  SiteAdapter(
    id: 'xiaohongshu',
    label: '小红书',
    hosts: ['xiaohongshu.com', 'www.xiaohongshu.com'],
    bodySelector: '.note-content, .desc, article',
    authorSelector: '.author-wrapper .name, .username',
    dateSelector: '.date, .note-time',
  ),
  SiteAdapter(
    id: 'twitter-x',
    label: 'X / Twitter',
    hosts: ['x.com', 'twitter.com', 'mobile.twitter.com'],
    bodySelector: '[data-testid="tweetText"], article [lang]',
    authorSelector: '[data-testid="User-Name"] span, .username',
    dateSelector: 'time[datetime]',
  ),
  SiteAdapter(
    id: 'weibo',
    label: '微博',
    hosts: ['weibo.com', 'm.weibo.cn', 'weibo.cn'],
    bodySelector: '.WB_text, .note-text, article',
    authorSelector: '.WB_name, .username',
    dateSelector: '.WB_time, .time',
  ),
  SiteAdapter(
    id: 'bilibili',
    label: '哔哩哔哩',
    hosts: ['bilibili.com', 'www.bilibili.com', 'm.bilibili.com'],
    bodySelector: '#view_report, .article-content, .desc-info-text',
    authorSelector: '.up-name, .author-name',
    dateSelector: '.pubdate-ip-text, time',
  ),
  SiteAdapter(
    id: 'youtube',
    label: 'YouTube',
    hosts: ['youtube.com', 'www.youtube.com', 'm.youtube.com', 'youtu.be'],
    bodySelector: '#description-inline-expander, #description',
    authorSelector: '#owner-name, #channel-name',
    dateSelector: 'time#publish-date, .date-text',
  ),
  SiteAdapter(
    id: 'juejin',
    label: '掘金',
    hosts: ['juejin.cn'],
    bodySelector: '.article-content, .markdown-body, article',
    authorSelector: '.author-name, .username',
    dateSelector: '.time, .article-time',
  ),
  SiteAdapter(
    id: 'jianshu',
    label: '简书',
    hosts: ['jianshu.com', 'www.jianshu.com'],
    bodySelector: '.article .show-content, .post-content',
    authorSelector: '.author-name, .nickname',
    dateSelector: '.publish-time, .time',
  ),
];

String _normalizeHost(String host) {
  var h = host.toLowerCase();
  if (h.startsWith('www.')) h = h.substring(4);
  final colon = h.indexOf(':');
  if (colon >= 0) h = h.substring(0, colon);
  return h;
}

/// Returns the matching adapter for [url], or null when no registry entry
/// matches (caller then uses generic heuristics).
SiteAdapter? matchSiteAdapter(String url) {
  final uri = Uri.tryParse(url.trim());
  final host = uri?.host;
  if (host == null || host.isEmpty) return null;
  final normalized = _normalizeHost(host);

  SiteAdapter? best;
  var bestSpecificity = -1;
  for (final adapter in siteAdapters) {
    for (final registered in adapter.hosts) {
      final reg = _normalizeHost(registered);
      final exact = normalized == reg;
      final subdomain = !exact && normalized.endsWith('.$reg');
      if (exact || subdomain) {
        final specificity = exact ? reg.length + 1 : reg.length;
        if (specificity > bestSpecificity) {
          best = adapter;
          bestSpecificity = specificity;
        }
      }
    }
  }
  return best;
}
