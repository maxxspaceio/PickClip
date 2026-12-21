/**
 * Raw-HTML metadata and body-text extraction (pure functions, Node-testable).
 *
 * `content.ts` scores DOM blocks collected live from the open tab; this module
 * parses an HTML string fetched for a manually pasted link, so the same
 * metadata rules apply without a content script being injected.
 */
import { estimateStats } from './extract';
import { siteNameFromUrl } from './url';

export interface PagePreview {
  title: string;
  siteName: string;
  author: string;
  description: string;
  publishedAt: string;
  favicon: string;
  content: string;
  wordCount: number;
  readingMinutes: number;
}

const META_TAG = /<meta\b[^>]*>/gi;
const TITLE_TAG = /<title\b[^>]*>([\s\S]*?)<\/title>/i;
const COMMENT = /<!--[\s\S]*?-->/g;
const DROPPED_BLOCK = /<(script|style|noscript|svg|template)\b[^>]*>[\s\S]*?<\/\1>/gi;
const ARTICLE_TAG = /<article\b[^>]*>([\s\S]*?)<\/article>/i;
const MAIN_TAG = /<main\b[^>]*>([\s\S]*?)<\/main>/i;
const BODY_TAG = /<body\b[^>]*>([\s\S]*?)<\/body>/i;
const FAVICON_LINK = /<link\b[^>]*rel\s*=\s*"[^"]*(?:icon|shortcut icon)[^"]*"[^>]*>/i;

function attr(tag: string, key: string): string {
  const dq = new RegExp(`${key}\\s*=\\s*"([^"]*)"`, 'i');
  const dqMatch = dq.exec(tag);
  if (dqMatch) return dqMatch[1];
  const sq = new RegExp(`${key}\\s*=\\s*'([^']*)'`, 'i');
  return sq.exec(tag)?.[1] ?? '';
}

function metaContent(html: string, names: string[]): string {
  const wanted = new Set(names.map((n) => n.toLowerCase()));
  let match: RegExpExecArray | null;
  META_TAG.lastIndex = 0;
  while ((match = META_TAG.exec(html))) {
    const tag = match[0];
    const key = (attr(tag, 'property') || attr(tag, 'name')).toLowerCase();
    if (wanted.has(key)) {
      const content = attr(tag, 'content');
      if (content.trim()) return content;
    }
  }
  return '';
}

function decodeEntities(input: string): string {
  let text = input
    .replace(/&amp;/g, '&')
    .replace(/&lt;/g, '<')
    .replace(/&gt;/g, '>')
    .replace(/&quot;/g, '"')
    .replace(/&#39;/g, "'")
    .replace(/&apos;/g, "'")
    .replace(/&nbsp;/g, ' ');
  text = text.replace(/&#x([0-9a-fA-F]+);|&#(\d+);/g, (raw, hex: string | undefined, dec: string | undefined) => {
    const code = hex !== undefined ? parseInt(hex, 16) : parseInt(dec ?? '', 10);
    return Number.isFinite(code) ? String.fromCharCode(code) : raw;
  });
  return text;
}

function resolveUrl(href: string, baseUrl: string): string {
  try {
    return new URL(href, baseUrl).toString();
  } catch {
    return href;
  }
}

function mainRegion(html: string): string {
  const article = ARTICLE_TAG.exec(html);
  if (article) return article[1];
  const main = MAIN_TAG.exec(html);
  if (main) return main[1];
  const body = BODY_TAG.exec(html);
  return body ? body[1] : html;
}

function extractMainText(html: string): string {
  let region = mainRegion(html);
  region = region.replace(COMMENT, ' ');
  region = region.replace(DROPPED_BLOCK, ' ');
  region = region.replace(/<[^>]+>/g, ' ');
  const text = decodeEntities(region).replace(/\s+/g, ' ').trim();
  return text.length <= 20000 ? text : text.slice(0, 20000);
}

/** Parses raw [html] fetched from [baseUrl] into metadata and main text. */
export function parseHtmlPreview(html: string, baseUrl: string): PagePreview {
  const title = metaContent(html, ['og:title', 'twitter:title']) ||
    TITLE_TAG.exec(html)?.[1] || '';
  const siteName = metaContent(html, ['og:site_name']) || siteNameFromUrl(baseUrl);
  const author = metaContent(html, ['article:author', 'og:author', 'author', 'twitter:creator']);
  const description = metaContent(html, ['og:description', 'description']);
  const publishedAt = metaContent(html, ['article:published_time', 'og:article:published_time', 'date', 'publishdate']);

  const faviconMatch = FAVICON_LINK.exec(html);
  const faviconHref = faviconMatch ? attr(faviconMatch[0], 'href') : '';
  const favicon = faviconHref ? resolveUrl(faviconHref, baseUrl) : '';

  const content = extractMainText(html);
  const stats = estimateStats(content);

  return {
    title: title.trim(),
    siteName: siteName.trim(),
    author: author.trim(),
    description: description.trim(),
    publishedAt: publishedAt.trim(),
    favicon,
    content,
    wordCount: stats.wordCount,
    readingMinutes: stats.readingMinutes,
  };
}
