/**
 * 弹窗可复用纯逻辑（无 DOM、无 chrome API，可在 Node 单测中运行）。
 *
 * 与 popup.ts 的 DOM 交互解耦：这里只做配置判断、按钮文案选择、正文摘要
 * 截断与预览视图模型组装；popup.ts 负责读取/写入 DOM 与浏览器 API。
 */
import { validateHttpUrl, siteNameFromUrl } from './url';
import type { PageExtract } from './content';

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
