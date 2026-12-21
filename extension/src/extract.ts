/**
 * 正文提取的纯逻辑部分。
 *
 * content script 负责从 DOM 收集候选块（段落、标题、列表项），
 * 这里只做打分与挑选，便于在 Node 下单测，不依赖浏览器 DOM。
 */

export interface TextBlock {
  text: string;
  tag: string; // p / h1-h6 / li / div / blockquote ...
}

export interface PageMeta {
  title: string;
  siteName: string;
  author: string;
  publishedAt: string; // ISO 或原始字符串
  favicon: string;
}

/** 块打分：长度为主，段落/引用加权，导航/短块降权。 */
export function scoreBlock(block: TextBlock): number {
  const text = block.text.trim();
  if (text.length < 20) return 0;
  let score = text.length;
  const tag = block.tag.toLowerCase();
  if (tag === 'p' || tag === 'blockquote' || tag === 'li') score *= 1.2;
  if (tag.startsWith('h')) score *= 0.6; // 标题不进正文
  // 链接密集、短词重复的块通常是导航/广告
  const linkCount = (text.match(/https?:\/\//g) || []).length;
  if (linkCount > 3) score *= 0.5;
  return score;
}

/**
 * 从候选块中选出正文：按分数排序，取累计长度达到阈值的连续高分块，
 * 去重后按原文顺序拼接。
 */
export function pickMainText(blocks: TextBlock[], maxChars = 20000): string {
  const scored = blocks
    .map((b, i) => ({ ...b, i, score: scoreBlock(b) }))
    .filter((b) => b.score > 0)
    .sort((a, b) => b.score - a.score);

  const chosen = new Set<number>();
  const seenText = new Set<string>();
  let total = 0;
  for (const b of scored) {
    if (total >= maxChars) break;
    // The DOM selector can match the same paragraph via several selectors;
    // keep the first occurrence and skip duplicate text blocks.
    const normalized = b.text.trim();
    if (seenText.has(normalized)) continue;
    seenText.add(normalized);
    chosen.add(b.i);
    total += b.text.length;
  }
  return blocks
    .filter((_, i) => chosen.has(i))
    .map((b) => b.text.trim())
    .filter(Boolean)
    .join('\n\n');
}

/** 从 meta 标签与 document 标题中提取页面元数据（纯函数，输入为已收集字段）。 */
export function resolveMeta(input: {
  docTitle?: string;
  ogTitle?: string;
  ogSiteName?: string;
  ogAuthor?: string;
  authorMeta?: string;
  articlePublished?: string;
  ogFavicon?: string;
  hostname?: string;
}): PageMeta {
  const title = (input.ogTitle || input.docTitle || '').trim();
  const siteName = (input.ogSiteName || input.hostname || '').trim();
  const author = (input.ogAuthor || input.authorMeta || '').trim();
  const publishedAt = (input.articlePublished || '').trim();
  const favicon = (input.ogFavicon || '').trim();
  return { title, siteName, author, publishedAt, favicon };
}

/** 估算字数与阅读时长（中文按字符、英文按词，粗估）。 */
export function estimateStats(text: string): { wordCount: number; readingMinutes: number } {
  const cjk = (text.match(/[\u4e00-\u9fff]/g) || []).length;
  const words = (text.match(/[A-Za-z0-9]+/g) || []).length;
  const wordCount = cjk + words;
  const readingMinutes = Math.max(1, Math.round(wordCount / 400));
  return { wordCount, readingMinutes };
}
