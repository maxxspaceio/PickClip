/**
 * URL 规范化与正文哈希（纯函数，可在 Node 单测中运行）。
 * 与 Flutter 端 url_normalizer.dart 保持同一套规则。
 */

/** 常见跟踪参数，剪藏时剥离。 */
const TRACKING_PARAMS = new Set([
  'utm_source', 'utm_medium', 'utm_campaign', 'utm_term', 'utm_content',
  'utm_id', 'utm_name', 'utm_brand', 'utm_social',
  'fbclid', 'gclid', 'gbraid', 'wbraid', 'msclkid', 'mc_cid', 'mc_eid',
  'ref', 'ref_src', 'ref_url', 'spm', 'scm', 'share_source', 'share_medium',
  'from', 'source', 'isappinstalled', 'igshid', 'twclid', 'yclid',
]);

/**
 * 规范化 URL：去跟踪参数、去 fragment、小写 host、去掉根路径之外的尾部斜杠。
 * 解析失败时原样返回（不抛异常，保证剪藏流程不中断）。
 */
export function canonicalizeUrl(raw: string): string {
  const trimmed = raw.trim();
  if (!trimmed) return trimmed;
  try {
    const u = new URL(trimmed);
    u.hash = '';
    for (const key of Array.from(u.searchParams.keys())) {
      if (TRACKING_PARAMS.has(key.toLowerCase())) u.searchParams.delete(key);
    }
    // 保留其余查询参数（可能是文章分页/锚点），但去掉空值
    for (const [k, v] of Array.from(u.searchParams.entries())) {
      if (v === '') u.searchParams.delete(k);
    }
    // 按键排序剩余参数：参数顺序不同的同一链接归一为同一 canonical URL，便于去重。
    const sorted = Array.from(u.searchParams.entries()).sort(([a], [b]) =>
      a.localeCompare(b),
    );
    u.searchParams.forEach((_, k) => u.searchParams.delete(k));
    for (const [k, v] of sorted) u.searchParams.set(k, v);
    u.hostname = u.hostname.toLowerCase();
    let path = u.pathname;
    if (path.length > 1 && path.endsWith('/')) path = path.slice(0, -1);
    u.pathname = path;
    return u.toString();
  } catch {
    return trimmed;
  }
}

/** 提取站点名：优先 og:site_name，否则取 host 去掉 www.。 */
export function siteNameFromUrl(url: string): string {
  try {
    const u = new URL(url);
    return u.hostname.replace(/^www\./, '');
  } catch {
    return '';
  }
}

/** 为用户手动输入、省略协议的链接补全 `https://`。 */
export function ensureScheme(raw: string): string {
  const trimmed = raw.trim();
  if (!trimmed) return trimmed;
  if (trimmed.startsWith('http://') || trimmed.startsWith('https://')) return trimmed;
  if (trimmed.startsWith('//')) return `https:${trimmed}`;
  return `https://${trimmed}`;
}

/** 返回合法的 http(s) 链接字符串；非法协议或无法解析时返回 null。 */
export function validateHttpUrl(raw: string): string | null {
  const trimmed = raw.trim();
  if (!trimmed) return null;
  const scheme = /^([a-z][a-z0-9+.-]*):/i.exec(trimmed);
  if (scheme && !/^https?$/i.test(scheme[1])) return null;
  const ensured = ensureScheme(trimmed);
  try {
    const u = new URL(ensured);
    if (u.protocol !== 'http:' && u.protocol !== 'https:') return null;
    return u.toString();
  } catch {
    return null;
  }
}

/**
 * 正文哈希（SHA-256 hex），用于重复剪藏去重。
 * 浏览器与 Node 22 均提供 crypto.subtle；不可用时回退为简单字符串哈希。
 */
export async function contentHash(text: string): Promise<string> {
  const normalized = text.replace(/\s+/g, ' ').trim();
  if (!normalized) return '';
  try {
    const data = new TextEncoder().encode(normalized);
    const digest = await crypto.subtle.digest('SHA-256', data);
    return Array.from(new Uint8Array(digest))
      .map((b) => b.toString(16).padStart(2, '0'))
      .join('');
  } catch {
    // 兜底：非安全上下文（如旧版扩展环境）下的 FNV-1a
    let h = 0x811c9dc5;
    for (let i = 0; i < normalized.length; i++) {
      h ^= normalized.charCodeAt(i);
      h = Math.imul(h, 0x01000193) >>> 0;
    }
    return `fnv-${h.toString(16)}`;
  }
}
