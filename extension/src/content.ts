/**
 * 内容脚本：在页面内收集标题、元数据与正文候选块，响应 popup/background 的提取请求。
 * 纯打分逻辑在 extract.ts，这里只负责 DOM 采集。
 */
import { pickMainText, resolveMeta, estimateStats, type TextBlock } from './extract';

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
}

function metaContent(selector: string): string {
  const el = document.querySelector(selector);
  return el?.getAttribute('content')?.trim() ?? '';
}

function collectBlocks(): TextBlock[] {
  const blocks: TextBlock[] = [];
  const candidates = document.querySelectorAll(
    'article p, article li, article blockquote, main p, main li, main blockquote, p, li, blockquote',
  );
  candidates.forEach((el) => {
    const text = (el.textContent || '').replace(/\s+/g, ' ').trim();
    if (text) blocks.push({ text, tag: el.tagName.toLowerCase() });
  });
  return blocks;
}

function extractPage(): PageExtract {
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
  const content = pickMainText(collectBlocks());
  const stats = estimateStats(content);
  return {
    title: meta.title || document.title,
    siteName: meta.siteName,
    author: meta.author,
    publishedAt: meta.publishedAt,
    favicon: meta.favicon,
    url: location.href,
    content,
    wordCount: stats.wordCount,
    readingMinutes: stats.readingMinutes,
  };
}

chrome.runtime.onMessage.addListener((msg: any, _sender: any, sendResponse: any) => {
  if (msg?.type === 'WEAVECLIP_EXTRACT') {
    try {
      sendResponse({ ok: true, page: extractPage() });
    } catch (e) {
      sendResponse({ ok: false, error: String(e) });
    }
    return true;
  }
  return false;
});
