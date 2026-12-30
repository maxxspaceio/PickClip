/**
 * Raw-HTML metadata and body-text extraction (pure functions, Node-testable).
 *
 * `content.ts` scores DOM blocks collected live from the open tab; this module
 * parses an HTML string fetched for a manually pasted link, so the same
 * metadata rules apply without a content script being injected.
 *
 * Known limitations (see offline fixture tests):
 * * Login-walled pages (Zhihu, Xiaohongshu, X, Weibo …) expose only title and
 *   meta tags to an unauthenticated fetch; the body DOM needs a logged-in
 *   session or client-side rendering. The parser must not treat a login prompt
 *   as real body text: when content is empty the caller saves a URL-only clip.
 * * JS-rendered pages whose article text appears only after script execution
 *   are captured as metadata-only as well.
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
const FAVICON_LINK = /<link\b[^>]*rel\s*=\s*["'][^"']*(?:icon|shortcut icon)[^"']*["'][^>]*>/i;
const JSONLD_SCRIPT = /<script\b[^>]*type\s*=\s*["']application\/ld\+json["'][^>]*>([\s\S]*?)<\/script>/gi;

function attr(tag: string, key: string): string {
  const pattern = new RegExp(
    `${key}\\s*=\\s*(?:"([^"]*)|'([^']*)')`,
    'i',
  );
  const match = pattern.exec(tag);
  if (!match) return '';
  return match[1] ?? match[2] ?? '';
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
  // Microdata fallback: <meta itemprop="…"> on plain article pages.
  META_TAG.lastIndex = 0;
  while ((match = META_TAG.exec(html))) {
    const tag = match[0];
    const itemprop = attr(tag, 'itemprop').toLowerCase();
    if (wanted.has(itemprop)) {
      const content = attr(tag, 'content');
      if (content.trim()) return content;
    }
  }
  return '';
}

/** Reads JSON-LD author / datePublished / headline / description fallback. */
function jsonLd(html: string): Record<string, string> {
  const out: Record<string, string> = {};
  let match: RegExpExecArray | null;
  JSONLD_SCRIPT.lastIndex = 0;

  /** Display name for a string, Person/Organization object, or array of them. */
  const pickAuthor = (value: unknown): string | null => {
    if (value == null) return null;
    if (Array.isArray(value)) {
      for (const item of value) {
        const picked = pickAuthor(item);
        if (picked) return picked;
      }
      return null;
    }
    if (typeof value === 'string') return value.trim() || null;
    if (typeof value === 'object' && value !== null) {
      const name = (value as Record<string, unknown>).name;
      return typeof name === 'string' && name.trim() ? name : null;
    }
    return null;
  };

  /** Scalar string field, accepting a single value or a one-item list. */
  const pickScalar = (value: unknown): string | null => {
    if (value == null) return null;
    if (Array.isArray(value)) return value.length ? pickScalar(value[0]) : null;
    if (typeof value === 'string') return value.trim() || null;
    return null;
  };

  const absorb = (node: Record<string, unknown>): void => {
    const author = pickAuthor(node.author ?? node.creator);
    if (author != null && out.author == null) out.author = author;
    const datePublished = pickScalar(node.datePublished ?? node.dateCreated);
    if (datePublished != null && out.datePublished == null) out.datePublished = datePublished;
    const nodeHeadline = pickScalar(node.headline) ?? pickScalar(node.name);
    // An explicit headline on a later article node overrides a website name
    // picked from an earlier graph entry; name stays a last resort.
    if (node.headline != null) {
      out.headline = nodeHeadline ?? out.headline;
    } else if (nodeHeadline != null && out.headline == null) {
      out.headline = nodeHeadline;
    }
    const description = pickScalar(node.description);
    if (description != null && out.description == null) out.description = description;
  };

  while ((match = JSONLD_SCRIPT.exec(html))) {
    let decoded: unknown;
    try {
      decoded = JSON.parse(match[1]);
    } catch {
      continue;
    }
    const nodes = Array.isArray(decoded) ? decoded : [decoded];
    for (const raw of nodes) {
      if (typeof raw !== 'object' || raw === null) continue;
      const node = raw as Record<string, unknown>;
      const graph = node['@graph'];
      if (Array.isArray(graph)) {
        for (const entry of graph) {
          if (typeof entry === 'object' && entry !== null) absorb(entry as Record<string, unknown>);
        }
      }
      absorb(node);
    }
  }
  return out;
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
    // The base URL keeps its query string and anchor; relative hrefs resolve
    // against the final redirected page the caller passed in.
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
  const ld = jsonLd(html);
  const title =
    metaContent(html, ['og:title', 'twitter:title', 'title', 'headline']) ||
    ld.headline ||
    TITLE_TAG.exec(html)?.[1] ||
    '';
  const siteName = metaContent(html, ['og:site_name']) || siteNameFromUrl(baseUrl);
  const author =
    metaContent(html, ['article:author', 'og:author', 'author', 'twitter:creator', 'dc.creator']) ||
    ld.author ||
    '';
  const description =
    metaContent(html, ['og:description', 'description', 'twitter:description']) || ld.description || '';
  const publishedAt =
    metaContent(html, ['article:published_time', 'og:article:published_time', 'date', 'publishdate', 'article:published', 'dc.date', 'datepublished', 'datecreated']) ||
    ld.datePublished ||
    '';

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
