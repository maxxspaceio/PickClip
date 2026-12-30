/**
 * 弹窗可复用纯逻辑（无 DOM、无 chrome API，可在 Node 单测中运行）。
 *
 * 与 popup.ts 的 DOM 交互解耦：这里只做配置判断、按钮文案选择、正文摘要
 * 截断与预览视图模型组装；popup.ts 负责读取/写入 DOM 与浏览器 API。
 */
import { validateHttpUrl, siteNameFromUrl } from './url';
import type { PageExtract } from './content';
import type { QueuedEntry } from './queue';

/** 后端所需的最小配置字段。 */
export interface BackendConfig {
  supabaseUrl: string;
  anonKey: string;
}

/** Supabase 后端是否已填写（URL 与 Anon Key 均非空白）。 */
export function isBackendConfigured(cfg: BackendConfig): boolean {
  return cfg.supabaseUrl.trim() !== '' && cfg.anonKey.trim() !== '';
}

/**
 * 剪藏按钮文案：手动链接为合法 http(s) 地址时显示「剪藏此链接」，
 * 其余情况（留空或格式无效）显示「剪藏当前页」。
 */
export function clipButtonLabel(manualUrl: string): string {
  return validateHttpUrl(manualUrl) ? '剪藏此链接' : '剪藏当前页';
}

/**
 * 正文摘要截断：折叠多余空白，超过 max 字符时截断并补省略号；
 * 空正文返回空字符串。
 */
export function truncateSummary(content: string, max = 140): string {
  const normalized = content.replace(/\s+/g, ' ').trim();
  if (normalized.length <= max) return normalized;
  return normalized.slice(0, max).trimEnd() + '…';
}

/**
 * Normalizes a tag list: trims each entry, drops blanks, and de-duplicates
 * preserving the first spelling and the input order. Matching is
 * case-insensitive so `AI` and `ai` collapse to a single tag, mirroring the
 * Flutter store's label merge (`_mergeLabels` / `normalizeCollectionNames`).
 */
export function normalizeTagList(tags: string[]): string[] {
  const seen = new Set<string>();
  const out: string[] = [];
  for (const raw of tags) {
    const name = raw.trim();
    if (!name) continue;
    const key = name.toLowerCase();
    if (seen.has(key)) continue;
    seen.add(key);
    out.push(name);
  }
  return out;
}

/**
 * Splits a free-text tag field on commas (`,，`), the Chinese enumeration
 * mark `、` and semicolons (`;；`), then normalizes the result through
 * [normalizeTagList]. Whitespace around each tag is trimmed and blanks are
 * dropped; repeated tags collapse to the first spelling.
 */
export function parseTagsInput(input: string): string[] {
  return normalizeTagList(input.split(/[,，、;；]/));
}

/**
 * Merges AI-provided tags with manually entered tags. AI tags keep priority
 * (their spelling and order come first); manual tags follow, with case-
 * insensitive duplicate suppression across the two lists.
 */
export function mergeTags(aiTags: string[], manualTags: string[]): string[] {
  return normalizeTagList([...aiTags, ...manualTags]);
}

/** 预览块的视图模型，供 popup.ts 直接填充 DOM。 */
export interface PreviewModel {
  title: string;
  host: string;
  summary: string;
  wordCount: number;
  readingMinutes: number;
  /** 仅网址回退：页面正文抓取失败，只保存了链接。 */
  fallbackOnly: boolean;
}

/**
 * 由提取结果组装预览模型。
 * @param page 页面提取结果（或仅网址回退结果）
 * @param fallbackOnly 是否为抓取失败后的仅网址回退
 */
export function buildPreviewModel(page: PageExtract, fallbackOnly: boolean): PreviewModel {
  const host = page.siteName || siteNameFromUrl(page.url);
  const title = page.title || host || page.url;
  const summary = page.content
    ? truncateSummary(page.content)
    : fallbackOnly
      ? '未能抓取页面正文，将仅保存网址'
      : '暂无正文摘要';
  return {
    title,
    host,
    summary,
    wordCount: page.wordCount,
    readingMinutes: page.readingMinutes,
    fallbackOnly,
  };
}

/** 离线队列表条目的视图模型，供 popup.ts 直接填充 DOM。 */
export interface QueueEntryModel {
  id: string;
  title: string;
  url: string;
  host: string;
  /** Number of failed flush attempts so far; 0 before the first failure. */
  attempts: number;
  /** Whether a retained failure message is present. */
  hasError: boolean;
  /** Trimmed most-recent failure message; empty when none. */
  error: string;
  /** Short retry / status label shown next to the entry. */
  retryLabel: string;
}

/** Empty-queue status message shown when no entry is pending. */
export const QUEUE_EMPTY_TEXT = '离线队列为空，暂无待同步条目。';

/**
 * Assembles a queue list model from a persisted [QueuedEntry]. Title falls
 * back to the host, then the raw URL; the retry label distinguishes a fresh
 * pending entry from one that has already failed at least once.
 */
export function buildQueueEntryModel(entry: QueuedEntry): QueueEntryModel {
  const item = entry.item;
  const host = item.site_name?.trim() || siteNameFromUrl(item.url);
  const title = item.title.trim() || host || item.url;
  const attempts = entry.attempts ?? 0;
  const error = entry.error?.trim() ?? '';
  return {
    id: entry.id,
    title,
    url: item.url,
    host,
    attempts,
    hasError: error.length > 0,
    error,
    retryLabel: attempts > 0 ? `重试 ${attempts} 次` : '待同步',
  };
}
