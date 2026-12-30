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
  /** Number of failed flush attempts so far; absent or 0 before the first failure. */
  attempts?: number;
  /** Human-readable message for the most recent flush failure; cleared on success. */
  error?: string;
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

/** Default number of failed attempts an entry may have before it is dropped. */
export const DEFAULT_MAX_RETRIES = 3;

/**
 * Exponential backoff delay before a retry of [attempt] (1-based), capped at
 * [options.capMs]. Pure calculation; the actual scheduled retry lives in the
 * flush caller. Scaling mirrors the Dart background queue's retry policy.
 */
export function retryDelayMs(
  attempt: number,
  options: { baseMs?: number; factor?: number; capMs?: number } = {},
): number {
  const base = options.baseMs ?? 1000;
  const factor = options.factor ?? 2;
  const scaled = base * Math.pow(factor, Math.max(0, attempt - 1));
  const cap = options.capMs;
  const value = cap != null && scaled > cap ? cap : scaled;
  return Math.round(value);
}

/** True when a persisted row carries the fields enqueue/flush rely on. */
function isValidEntry(entry: unknown): entry is QueuedEntry {
  if (typeof entry !== 'object' || entry === null) return false;
  const row = entry as Partial<QueuedEntry>;
  return (
    typeof row.id === 'string' &&
    row.id.length > 0 &&
    typeof row.dedupeKey === 'string' &&
    row.dedupeKey.length > 0 &&
    typeof row.item === 'object' &&
    row.item !== null &&
    typeof (row.item as ClipPayload).id === 'string'
  );
}

/**
 * Filters persisted rows down to well-formed entries and normalizes retry
 * bookkeeping. Rows written by an older build, or left half-written after a
 * crash / service-worker reload, are dropped instead of aborting the next
 * flush or enqueue, so one unrecoverable row cannot block the recovered
 * queue.
 */
export function sanitizeEntries(raw: unknown): QueuedEntry[] {
  if (!Array.isArray(raw)) return [];
  const result: QueuedEntry[] = [];
  for (const entry of raw) {
    if (!isValidEntry(entry)) continue;
    const attempts =
      typeof entry.attempts === 'number' &&
      Number.isFinite(entry.attempts) &&
      entry.attempts >= 0
        ? Math.floor(entry.attempts)
        : 0;
    const rawError = typeof entry.error === 'string' ? entry.error.trim() : '';
    result.push({
      id: entry.id,
      item: entry.item,
      tags: Array.isArray(entry.tags)
        ? entry.tags.filter((t): t is string => typeof t === 'string')
        : [],
      queuedAt:
        typeof entry.queuedAt === 'string' && entry.queuedAt.length > 0
          ? entry.queuedAt
          : new Date(0).toISOString(),
      dedupeKey: entry.dedupeKey,
      attempts,
      ...(rawError ? { error: rawError } : {}),
    });
  }
  return result;
}

/** Adds an item to the queue, replacing any earlier entry with the same key. */
export async function enqueue(
  store: QueueStore,
  item: ClipPayload,
  tags: string[],
): Promise<QueuedEntry[]> {
  const entries = sanitizeEntries(await store.read());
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

/** Well-formed pending entries with their retry bookkeeping and failure detail. */
export async function listEntries(store: QueueStore): Promise<QueuedEntry[]> {
  return sanitizeEntries(await store.read());
}

/**
 * Removes a pending entry by id without flushing it. Returns true when an
 * entry was removed, false for an unknown id. The entry's tags and dedupe
 * record are dropped together so it will not replay on the next flush.
 */
export async function cancelEntry(
  store: QueueStore,
  id: string,
): Promise<boolean> {
  const entries = sanitizeEntries(await store.read());
  const kept = entries.filter((e) => e.id !== id);
  if (kept.length === entries.length) return false;
  await store.write(kept);
  return true;
}

export interface QueueClient {
  upsertItem(item: ClipPayload): Promise<void>;
  syncTags(itemId: string, names: string[]): Promise<void>;
}

export interface FlushResult {
  /** Entries uploaded this round. */
  uploaded: number;
  /** Failed entries retained for a later flush within the retry budget. */
  failed: number;
  /** Failed entries dropped permanently after exhausting the retry budget. */
  abandoned: number;
}

export interface FlushQueueOptions {
  /** Max failed attempts before an entry is permanently dropped. */
  maxRetries?: number;
}

/**
 * Replays the queue against a signed-in client. Successful entries are
 * removed; failures stay queued until [options.maxRetries] failures, after
 * which the entry is abandoned so a permanently broken clip does not block
 * the queue forever. Returns counts so the popup can report recovered clips.
 */
export async function flushQueue(
  store: QueueStore,
  client: QueueClient,
  options: FlushQueueOptions = {},
): Promise<FlushResult> {
  const maxRetries = options.maxRetries ?? DEFAULT_MAX_RETRIES;
  const stored = sanitizeEntries(await store.read());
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
  let abandoned = 0;

  for (const entry of entries) {
    try {
      await client.upsertItem(entry.item);
      await client.syncTags(entry.item.id, entry.tags);
      // Successful entries are dropped from `remaining`, so any retained
      // failure message never survives a successful flush.
      uploaded += 1;
    } catch (err) {
      const attempts = (entry.attempts ?? 0) + 1;
      const message = err instanceof Error && err.message.trim()
        ? err.message.trim()
        : String(err ?? 'flush failed');
      if (attempts <= maxRetries) {
        remaining.push({ ...entry, attempts, error: message });
        failed += 1;
      } else {
        abandoned += 1;
      }
    }
  }

  await store.write(remaining);
  return { uploaded, failed, abandoned };
}

/** In-memory queue store for tests and non-chrome fallback. */
export class MemoryQueueStore implements QueueStore {
  private entries: QueuedEntry[] = [];

  async read(): Promise<QueuedEntry[]> {
    return this.entries.map((e) => ({ ...e, tags: [...e.tags] }));
  }

  async write(entries: QueuedEntry[]): Promise<void> {
    this.entries = sanitizeEntries(entries).map((e) => ({
      ...e,
      tags: [...e.tags],
    }));
  }
}

/** `chrome.storage.local` backed queue store (service worker / popup). */
export function chromeQueueStore(): QueueStore {
  return {
    async read(): Promise<QueuedEntry[]> {
      const data = await chrome.storage.local.get(QUEUE_KEY);
      return sanitizeEntries(data[QUEUE_KEY]);
    },
    async write(entries: QueuedEntry[]): Promise<void> {
      await chrome.storage.local.set({ [QUEUE_KEY]: entries });
    },
  };
}
