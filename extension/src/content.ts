/**
 * 内容脚本：在页面内收集标题、元数据与正文候选块，响应 popup/background 的提取请求。
 * 纯打分逻辑在 extract.ts，站点选择器在 site_adapters.ts；这里只负责 DOM 采集。
 */
import { pickMainText, resolveMeta, estimateStats, type TextBlock } from './extract';
import { matchAdapter } from './site_adapters';

export interface PageExtract {
  title: string;
  siteName: string;
  author: string;
  publishedAt: string;
  favicon: string;
  url: string;
  content: string;
  wordCount: number;
  readingMinutes: number;
  /** 命中的平台适配器 id；未命中为空字符串。 */
  platform: string;
}

function metaContent(selector: string): string {
  const el = document.querySelector(selector);
  return el?.getAttribute('content')?.trim() ?? '';
}

/** 适配器选择器取值：优先容器内查找，再退回全局；返回首个非空文本。 */
function selectorText(selectors?: string): string {
  if (!selectors) return '';
  for (const selector of selectors.split(',').map((s) => s.trim())) {
    if (!selector) continue;
    const el = document.querySelector(selector);
    const text = (el?.textContent || '').replace(/\s+/g, ' ').trim();
    if (text) return text;
  }
  return '';
}

function collectBlocks(): TextBlock[] {
  const adapter = matchAdapter(location.href);
  const bodyRoot = adapter?.bodySelector
    ? document.querySelector(adapter.bodySelector)
    : null;
  const scope = bodyRoot ?? document;
  const candidates = scope.querySelectorAll(
    'article p, article li, article blockquote, main p, main li, main blockquote, p, li, blockquote',
  );
  const blocks: TextBlock[] = [];
  candidates.forEach((el) => {
    const text = (el.textContent || '').replace(/\s+/g, ' ').trim();
    if (text) blocks.push({ text, tag: el.tagName.toLowerCase() });
  });
  return blocks;
}

function extractPage(): PageExtract {
  const adapter = matchAdapter(location.href);
  const meta = resolveMeta({
    docTitle: document.title,
    ogTitle: metaContent('meta[property="og:title"]'),
    ogSiteName: metaContent('meta[property="og:site_name"]'),
    ogAuthor: metaContent('meta[property="og:author"]') || metaContent('meta[name="author"]'),
    authorMeta: metaContent('meta[name="author"]'),
    articlePublished:
      metaContent('meta[property="article:published_time"]') ||
      metaContent('meta[name="publishdate"]') ||
      metaContent('meta[name="date"]'),
    ogFavicon:
      document.querySelector('link[rel="icon"]')?.getAttribute('href') ??
      document.querySelector('link[rel="shortcut icon"]')?.getAttribute('href') ??
      '',
    hostname: location.hostname,
  });
  // 适配器选择器优先；拿不到再回退 meta 启发式。
  const author = selectorText(adapter?.authorSelector) || meta.author;
  const publishedAt = selectorText(adapter?.dateSelector) || meta.publishedAt;
  const siteName = meta.siteName || adapter?.label || '';
  const content = pickMainText(collectBlocks());
  const stats = estimateStats(content);
  return {
    title: meta.title || document.title,
    siteName,
    author,
    publishedAt,
    favicon: meta.favicon,
    url: location.href,
    content,
    wordCount: stats.wordCount,
    readingMinutes: stats.readingMinutes,
    platform: adapter?.id ?? '',
  };
}

chrome.runtime.onMessage.addListener((msg: any, _sender: any, sendResponse: any) => {
  if (msg?.type === 'PICKCLIP_EXTRACT') {
    try {
      sendResponse({ ok: true, page: extractPage() });
    } catch (e) {
      sendResponse({ ok: false, error: String(e) });
    }
    return true;
  }
  return false;
});
