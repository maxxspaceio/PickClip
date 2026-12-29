/**
 * Persistent offline queue for clipped items.
 *
 * When the extension is signed out, or the network drops, clips are written
 * to `chrome.storage.local` instead of being discarded. Once a session is
 * available, [flushQueue] replays the queue; duplicates are collapsed by
 * canonical URL + content hash so a repeated clip does not post twice.
 *
 * The storage backend is injected ([QueueStore]) so the queue can be exercised
 * in Node unit tests without the `chrome` global.
 */

import type { ClipPayload } from './supabase';

export interface QueuedEntry {
  id: string;
  item: ClipPayload;
  tags: string[];
  queuedAt: string;
  dedupeKey: string;
}

export interface QueueStore {
  read(): Promise<QueuedEntry[]>;
  write(entries: QueuedEntry[]): Promise<void>;
}

/** Storage key for the persisted queue array in `chrome.storage.local`. */
export const QUEUE_KEY = 'pickclip.queue';

/** Stable dedupe key: canonical URL + body hash (hash may be empty). */
export function dedupeKey(item: Pick<ClipPayload, 'canonical_url' | 'content_hash'>): string {
  return `${item.canonical_url}::${item.content_hash ?? ''}`;
}

/** Adds an item to the queue, replacing any earlier entry with the same key. */
export async function enqueue(
  store: QueueStore,
  item: ClipPayload,
  tags: string[],
): Promise<QueuedEntry[]> {
  const entries = await store.read();
  const key = dedupeKey(item);
  const kept = entries.filter((e) => e.dedupeKey !== key);
  kept.push({
    id: item.id,
    item,
    tags: [...tags],
    queuedAt: new Date().toISOString(),
    dedupeKey: key,
  });
  await store.write(kept);
  return kept;
}

/** Number of pending entries currently held in the queue. */
export async function queueCount(store: QueueStore): Promise<number> {
  return (await store.read()).length;
}

export interface QueueClient {
  upsertItem(item: ClipPayload): Promise<void>;
  syncTags(itemId: string, names: string[]): Promise<void>;
}

/**
 * Replays the queue against a signed-in client. Successful entries are
 * removed; failures stay queued for the next flush. Returns counts so the
 * popup can report how many clips were recovered.
 */
export async function flushQueue(
  store: QueueStore,
  client: QueueClient,
): Promise<{ uploaded: number; failed: number }> {
  const stored = await store.read();
  // Defensive collapse: storage written by an older build, or by concurrent
  // extension contexts reading/writing the same array, may hold more than
  // one entry for a key. Keep the newest entry so a recovered clip is not
  // posted twice during replay.
  const latestByKey = new Map<string, QueuedEntry>();
  for (const entry of stored) {
    latestByKey.set(entry.dedupeKey, entry);
  }
  const entries = [...latestByKey.values()];
  const remaining: QueuedEntry[] = [];
  let uploaded = 0;
  let failed = 0;

  for (const entry of entries) {
    try {
      await client.upsertItem(entry.item);
      await client.syncTags(entry.item.id, entry.tags);
      uploaded += 1;
    } catch {
      remaining.push(entry);
      failed += 1;
    }
  }

  await store.write(remaining);
  return { uploaded, failed };
}

/** In-memory queue store for tests and non-chrome fallback. */
export class MemoryQueueStore implements QueueStore {
  private entries: QueuedEntry[] = [];

  async read(): Promise<QueuedEntry[]> {
    return this.entries.map((e) => ({ ...e, tags: [...e.tags] }));
  }

  async write(entries: QueuedEntry[]): Promise<void> {
    this.entries = entries.map((e) => ({ ...e, tags: [...e.tags] }));
  }
}

/** `chrome.storage.local` backed queue store (service worker / popup). */
export function chromeQueueStore(): QueueStore {
  return {
    async read(): Promise<QueuedEntry[]> {
      const data = await chrome.storage.local.get(QUEUE_KEY);
      const raw = data[QUEUE_KEY];
      return Array.isArray(raw) ? (raw as QueuedEntry[]) : [];
    },
    async write(entries: QueuedEntry[]): Promise<void> {
      await chrome.storage.local.set({ [QUEUE_KEY]: entries });
    },
  };
}
