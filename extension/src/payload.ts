/**
 * Shared ClipPayload builder used by both the background service worker
 * (offline queue) and the popup (direct upload). Keeping the row shape in one
 * place prevents the two entry points from drifting field by field.
 */

import type { PageExtract } from './content';
import type { ClipPayload } from './supabase';
import { canonicalizeUrl, contentHash, siteNameFromUrl } from './url';

export interface Enrichment {
  summary: string;
  category: string;
}

export interface BuiltClip {
  item: ClipPayload;
  tags: string[];
}

export async function buildClipPayload(
  page: PageExtract,
  tags: string[],
  enrichment: Enrichment | null,
  id: string,
): Promise<BuiltClip> {
  const canonical = canonicalizeUrl(page.url);
  const hash = await contentHash(page.content);
  const now = new Date().toISOString();

  const item: ClipPayload = {
    id,
    canonical_url: canonical,
    url: page.url,
    content_hash: hash,
    title: page.title,
    site_name: page.siteName || siteNameFromUrl(canonical),
    site_favicon: page.favicon || undefined,
    author: page.author || undefined,
    published_at: page.publishedAt || undefined,
    clipped_at: now,
    content: page.content,
    excerpt: enrichment?.summary || undefined,
    category_path: enrichment?.category || undefined,
    word_count: page.wordCount,
    reading_minutes: page.readingMinutes,
    metadata: {
      source: 'extension',
      hostname: siteNameFromUrl(canonical),
      ...(page.platform ? { sourcePlatform: page.platform } : {}),
    },
    revision: 1,
    device_source: 'extension',
  };

  return { item, tags: [...tags] };
}
