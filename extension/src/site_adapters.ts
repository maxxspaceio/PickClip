/**
 * 站点适配注册表（纯函数，可在 Node 下单测）。
 *
 * 每个适配器描述一个平台：匹配 host、平台标签（siteName 兜底）、正文容器、
 * 作者与日期选择器（CSS 选择器）。content script 在真实 DOM 上按选择器取值；
 * 未命中注册表的 host 回退到通用启发式（og/meta + 打分块）。
 *
 * 注意：登录墙、JS 渲染的社交时间线（X、小红书、知乎等）在未登录 / 无 DOM
 * 快照时拿不到正文；适配器只声明静态选择器，不承诺绕过登录或抓取私有数据。
 */

export interface SiteAdapter {
  /** 稳定标识，写入 metadata.sourcePlatform。 */
  id: string;
  /** 展示用平台名，作为 siteName 的兜底。 */
  label: string;
  /** 小写 host 后缀（含主域），匹配时忽略 www. 前缀与子域。 */
  hosts: string[];
  /** 正文容器选择器；命中不到时调用方回退 article/main/body。 */
  bodySelector?: string;
  /** 作者选择器；命中不到时回退 meta author。 */
  authorSelector?: string;
  /** 发布时间选择器；命中不到时回退 meta published_time。 */
  dateSelector?: string;
}

export const SITE_ADAPTERS: SiteAdapter[] = [
  {
    id: 'wechat-mp',
    label: '微信公众号',
    hosts: ['mp.weixin.qq.com'],
    bodySelector: '#js_content',
    authorSelector: '#js_name, .profile_nickname, .rich_media_meta_nickname',
    dateSelector: '#publish_time, .rich_media_meta_date',
  },
  {
    id: 'csdn',
    label: 'CSDN',
    hosts: ['blog.csdn.net', 'csdn.net'],
    bodySelector: '#article_content, .article_content, article',
    authorSelector: '.blog-profile-name, .nickname, #uid .nickname',
    dateSelector: '.time, .article-time, #publish-time',
  },
  {
    id: '51cto',
    label: '51CTO',
    hosts: ['51cto.com', 'blog.51cto.com'],
    bodySelector: '.article-content, .article_content, article',
    authorSelector: '.user-name, .nickname',
    dateSelector: '.time, .date, .article-time',
  },
  {
    id: '51blog',
    label: '51博客',
    hosts: ['51blog.net', 'blog.51blog.net'],
    bodySelector: '.article-content, .article_content, article',
    authorSelector: '.author, .nickname',
    dateSelector: '.date, .time',
  },
  {
    id: 'zhihu',
    label: '知乎',
    hosts: ['zhihu.com', 'www.zhihu.com'],
    bodySelector: '.Post-RichTextContainer, .RichText-inner, article, .AnswerCard',
    authorSelector: '.AuthorInfo-name, .UserLink-link, .QuestionAuthor-name',
    dateSelector: '.ContentItem-time, .AnswerItem-time, time',
  },
  {
    id: 'xiaohongshu',
    label: '小红书',
    hosts: ['xiaohongshu.com', 'www.xiaohongshu.com'],
    bodySelector: '.note-content, .desc, .note-text, article',
    authorSelector: '.author-wrapper .name, .username, .nickname',
    dateSelector: '.date, .note-time, time',
  },
  {
    id: 'twitter-x',
    label: 'X / Twitter',
    hosts: ['x.com', 'twitter.com', 'mobile.twitter.com'],
    bodySelector: '[data-testid="tweetText"], article [lang], article',
    authorSelector: '[data-testid="User-Name"] span, .username',
    dateSelector: 'time[datetime]',
  },
  {
    id: 'weibo',
    label: '微博',
    hosts: ['weibo.com', 'm.weibo.cn', 'weibo.cn'],
    bodySelector: '.WB_text, .note-text, article',
    authorSelector: '.WB_name, .username, .nickname',
    dateSelector: '.WB_time, .time, time',
  },
  {
    id: 'bilibili',
    label: '哔哩哔哩',
    hosts: ['bilibili.com', 'www.bilibili.com', 'm.bilibili.com'],
    bodySelector: '#view_report, .article-content, .desc-info-text, article',
    authorSelector: '.up-name, .username, .author-name',
    dateSelector: '.pubdate-ip-text, .video-date, time',
  },
  {
    id: 'youtube',
    label: 'YouTube',
    hosts: ['youtube.com', 'www.youtube.com', 'm.youtube.com', 'youtu.be'],
    bodySelector: '#description-inline-expander, #description, ytd-text-inline-expander',
    authorSelector: '#owner-name, .yt-channel-title, #channel-name',
    dateSelector: 'time#publish-date, .date-text, time',
  },
  {
    id: 'juejin',
    label: '掘金',
    hosts: ['juejin.cn'],
    bodySelector: '.article-content, .markdown-body, article',
    authorSelector: '.author-name, .username',
    dateSelector: '.time, .article-time',
  },
  {
    id: 'jianshu',
    label: '简书',
    hosts: ['jianshu.com', 'www.jianshu.com'],
    bodySelector: '.article .show-content, .post-content, article',
    authorSelector: '.author-name, .nickname',
    dateSelector: '.publish-time, .time',
  },
];

/** 去掉 host 的 www. 前缀与端口，小写化。 */
function normalizeHost(host: string): string {
  return host
    .toLowerCase()
    .replace(/^www\./, '')
    .replace(/:\d+$/, '');
}

/**
 * 按 URL 解析命中的适配器；未命中返回 null（调用方走通用启发式）。
 * 匹配规则：host 完全相等，或注册后缀是当前 host 的子域（如 blog.csdn.net 命中 csdn.net 条目时取更具体的条目）。
 */
export function matchAdapter(url: string): SiteAdapter | null {
  let host = '';
  try {
    host = normalizeHost(new URL(url).hostname);
  } catch {
    return null;
  }
  if (!host) return null;

  let best: { adapter: SiteAdapter; specificity: number } | null = null;
  for (const adapter of SITE_ADAPTERS) {
    for (const registered of adapter.hosts) {
      const reg = normalizeHost(registered);
      const exact = host === reg;
      const subdomain = !exact && host.endsWith(`.${reg}`);
      if (exact || subdomain) {
        // 更具体（更长）的 host 优先；exact 优先于子域。
        const specificity = exact ? reg.length + 1 : reg.length;
        if (!best || specificity > best.specificity) {
          best = { adapter, specificity };
        }
      }
    }
  }
  return best?.adapter ?? null;
}
