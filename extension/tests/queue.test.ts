import { test } from 'node:test';
import assert from 'node:assert/strict';
import {
  DEFAULT_MAX_RETRIES,
  MemoryQueueStore,
  cancelEntry,
  dedupeKey,
  enqueue,
  flushQueue,
  listEntries,
  queueCount,
  retryDelayMs,
  sanitizeEntries,
  type QueuedEntry,
  type QueueClient,
  type QueueStore,
} from '../src/queue';
import type { ClipPayload } from '../src/supabase';

function makeItem(id: string, url: string, hash: string): ClipPayload {
  return {
    id,
    canonical_url: url,
    url,
    content_hash: hash,
    title: `文章 ${id}`,
    clipped_at: '2026-12-21T01:00:00Z',
    revision: 1,
    device_source: 'extension',
  };
}

class FakeClient implements QueueClient {
  readonly upserted: string[] = [];
  readonly syncedTags: Record<string, string[]> = {};
  failIds = new Set<string>();

  async upsertItem(item: ClipPayload): Promise<void> {
    if (this.failIds.has(item.id)) throw new Error('network down');
    this.upserted.push(item.id);
  }

  async syncTags(itemId: string, names: string[]): Promise<void> {
    this.syncedTags[itemId] = names;
  }
}

test('enqueue stores entry and collapses duplicates by url + hash', async () => {
  const store = new MemoryQueueStore();
  const first = makeItem('i1', 'https://example.com/a', 'h1');
  await enqueue(store, first, ['AI']);

  const duplicate = makeItem('i2', 'https://example.com/a', 'h1');
  await enqueue(store, duplicate, ['阅读']);

  assert.equal(await queueCount(store), 1);
  const entries = await store.read();
  assert.equal(entries[0].id, 'i2');
  assert.deepEqual(entries[0].tags, ['阅读']);
});

test('different content hash keeps a separate queue entry', async () => {
  const store = new MemoryQueueStore();
  await enqueue(store, makeItem('i1', 'https://example.com/a', 'h1'), []);
  await enqueue(store, makeItem('i2', 'https://example.com/a', 'h2'), []);
  assert.equal(await queueCount(store), 2);
});

test('flushQueue uploads successful entries and keeps failures queued', async () => {
  const store = new MemoryQueueStore();
  await enqueue(store, makeItem('ok-1', 'https://example.com/1', 'h1'), ['科技']);
  await enqueue(store, makeItem('bad-1', 'https://example.com/2', 'h2'), ['设计']);
  await enqueue(store, makeItem('ok-2', 'https://example.com/3', 'h3'), []);

  const client = new FakeClient();
  client.failIds.add('bad-1');

  const result = await flushQueue(store, client);
  assert.deepEqual(result, { uploaded: 2, failed: 1, abandoned: 0 });
  assert.deepEqual(client.upserted, ['ok-1', 'ok-2']);
  assert.deepEqual(client.syncedTags['ok-1'], ['科技']);

  const remaining = await store.read();
  assert.equal(remaining.length, 1);
  assert.equal(remaining[0].id, 'bad-1');
  assert.equal(remaining[0].attempts, 1);
});

test('flushQueue collapses duplicate persisted entries for the same key', async () => {
  const store = new MemoryQueueStore();
  const older = makeItem('dup-1', 'https://example.com/a', 'h1');
  const newer = makeItem('dup-2', 'https://example.com/a', 'h1');
  const key = dedupeKey(older);
  await store.write([
    { id: older.id, item: older, tags: ['旧'], queuedAt: '2026-12-21T01:00:00Z', dedupeKey: key },
    { id: newer.id, item: newer, tags: ['新'], queuedAt: '2026-12-21T02:00:00Z', dedupeKey: key },
  ]);

  const client = new FakeClient();
  const result = await flushQueue(store, client);

  assert.deepEqual(result, { uploaded: 1, failed: 0, abandoned: 0 });
  assert.deepEqual(client.upserted, ['dup-2']);
  assert.deepEqual(client.syncedTags['dup-2'], ['新']);
  assert.equal(await queueCount(store), 0);
});

test('failed entry keeps incrementing attempts within the retry budget', async () => {
  const store = new MemoryQueueStore();
  await enqueue(store, makeItem('bad-1', 'https://example.com/2', 'h2'), ['设计']);
  const client = new FakeClient();
  client.failIds.add('bad-1');

  const first = await flushQueue(store, client, { maxRetries: 2 });
  assert.deepEqual(first, { uploaded: 0, failed: 1, abandoned: 0 });
  let remaining = await store.read();
  assert.equal(remaining[0].attempts, 1);

  const second = await flushQueue(store, client, { maxRetries: 2 });
  assert.deepEqual(second, { uploaded: 0, failed: 1, abandoned: 0 });
  remaining = await store.read();
  assert.equal(remaining[0].attempts, 2);
});

test('entry past the retry budget is abandoned and removed from the queue', async () => {
  const store = new MemoryQueueStore();
  await enqueue(store, makeItem('bad-1', 'https://example.com/2', 'h2'), ['设计']);
  const client = new FakeClient();
  client.failIds.add('bad-1');

  // First failure retained within budget (maxRetries = 1).
  const first = await flushQueue(store, client, { maxRetries: 1 });
  assert.deepEqual(first, { uploaded: 0, failed: 1, abandoned: 0 });
  assert.equal(await queueCount(store), 1);

  // Second failure exhausts the budget: dropped permanently, not retried.
  const second = await flushQueue(store, client, { maxRetries: 1 });
  assert.deepEqual(second, { uploaded: 0, failed: 0, abandoned: 1 });
  assert.equal(await queueCount(store), 0);
});

test('default retry budget matches DEFAULT_MAX_RETRIES', () => {
  assert.equal(DEFAULT_MAX_RETRIES, 3);
});

test('retryDelayMs scales exponentially and respects the cap', () => {
  assert.equal(retryDelayMs(1, { baseMs: 1000 }), 1000);
  assert.equal(retryDelayMs(2, { baseMs: 1000 }), 2000);
  assert.equal(retryDelayMs(3, { baseMs: 1000, capMs: 1500 }), 1500);
  assert.equal(retryDelayMs(0, { baseMs: 1000 }), 1000);
});

test('dedupeKey combines canonical url and body hash', () => {
  assert.equal(
    dedupeKey({ canonical_url: 'https://example.com/a', content_hash: 'h1' }),
    'https://example.com/a::h1',
  );
  assert.equal(
    dedupeKey({ canonical_url: 'https://example.com/a', content_hash: undefined }),
    'https://example.com/a::',
  );
});

test('sanitizeEntries drops malformed rows and normalizes retry bookkeeping', () => {
  const good = makeItem('ok', 'https://example.com/a', 'h1');
  const goodKey = dedupeKey(good);
  const raw = [
    null,
    'not-an-entry',
    { id: 'no-item', dedupeKey: goodKey }, // missing payload
    { id: 'no-key', item: good }, // missing dedupe key
    {
      id: 'bad-attempt',
      item: good,
      dedupeKey: goodKey,
      tags: [1, 'x', null],
      attempts: -3,
      queuedAt: '',
    },
    {
      id: 'ok',
      item: good,
      tags: ['AI'],
      queuedAt: '2026-12-21T01:00:00Z',
      dedupeKey: goodKey,
      attempts: 2,
    },
  ];

  const cleaned = sanitizeEntries(raw);

  assert.equal(cleaned.length, 2);
  const bad = cleaned.find((e) => e.id === 'bad-attempt')!;
  assert.equal(bad.attempts, 0);
  assert.deepEqual(bad.tags, ['x']);
  const kept = cleaned.find((e) => e.id === 'ok')!;
  assert.equal(kept.attempts, 2);
});

/** Store that serves pre-existing (possibly malformed) rows on read and
 * records whatever the queue persists on write, for reload/corruption tests. */
class BrokenReadStore implements QueueStore {
  readonly written: QueuedEntry[][] = [];

  constructor(private readonly raw: unknown[]) {}

  async read(): Promise<QueuedEntry[]> {
    return this.raw as QueuedEntry[];
  }

  async write(entries: QueuedEntry[]): Promise<void> {
    this.written.push(entries);
  }
}

test('flushQueue skips a corrupted persisted row and uploads valid entries', async () => {
  const good = makeItem('ok-1', 'https://example.com/1', 'h1');
  const store = new BrokenReadStore([
    null,
    { id: 'ghost', item: null, dedupeKey: 'ghost::x' },
    {
      id: good.id,
      item: good,
      tags: ['科技'],
      queuedAt: '2026-12-21T01:00:00Z',
      dedupeKey: dedupeKey(good),
    },
  ]);

  const client = new FakeClient();
  const result = await flushQueue(store, client);

  assert.deepEqual(result, { uploaded: 1, failed: 0, abandoned: 0 });
  assert.deepEqual(client.upserted, ['ok-1']);
  // The corrupted row never reaches the persisted remainder.
  assert.equal(store.written[0].length, 0);
});

test('enqueue discards malformed persisted rows when adding a fresh entry', async () => {
  const store = new BrokenReadStore([{ id: 'ghost', dedupeKey: 'ghost::x' }]);

  const fresh = makeItem('fresh', 'https://example.com/f', 'h9');
  const kept = await enqueue(store, fresh, ['阅读']);

  assert.equal(kept.length, 1);
  assert.equal(kept[0].id, 'fresh');
  assert.equal(store.written[0].length, 1);
});

test('failed entry retains the error message as failure detail', async () => {
  const store = new MemoryQueueStore();
  await enqueue(store, makeItem('bad-1', 'https://example.com/2', 'h2'), ['设计']);
  const client = new FakeClient();
  client.failIds.add('bad-1');

  const result = await flushQueue(store, client, { maxRetries: 2 });
  assert.deepEqual(result, { uploaded: 0, failed: 1, abandoned: 0 });

  const remaining = await listEntries(store);
  assert.equal(remaining.length, 1);
  assert.equal(remaining[0].id, 'bad-1');
  assert.equal(remaining[0].attempts, 1);
  assert.equal(remaining[0].error, 'network down');
});

test('recovered entry keeps no retained error after a successful flush', async () => {
  const store = new MemoryQueueStore();
  await enqueue(store, makeItem('bad-1', 'https://example.com/2', 'h2'), ['设计']);
  const failing = new FakeClient();
  failing.failIds.add('bad-1');
  await flushQueue(store, failing, { maxRetries: 2 });
  assert.equal((await listEntries(store))[0].error, 'network down');

  // Same client now accepts the item; the retained failure record must clear.
  const recovering = new FakeClient();
  const result = await flushQueue(store, recovering, { maxRetries: 2 });
  assert.deepEqual(result, { uploaded: 1, failed: 0, abandoned: 0 });
  assert.equal(await queueCount(store), 0);
});

test('cancelEntry removes a pending entry by id and reports presence', async () => {
  const store = new MemoryQueueStore();
  await enqueue(store, makeItem('keep', 'https://example.com/keep', 'h1'), []);
  await enqueue(store, makeItem('drop', 'https://example.com/drop', 'h2'), ['阅读']);

  assert.equal(await cancelEntry(store, 'drop'), true);
  assert.equal(await queueCount(store), 1);
  const entries = await listEntries(store);
  assert.deepEqual(entries.map((e) => e.id), ['keep']);

  assert.equal(await cancelEntry(store, 'missing'), false);
});

test('sanitizeEntries preserves a valid error and drops blank or non-string ones', () => {
  const good = makeItem('ok', 'https://example.com/a', 'h1');
  const goodKey = dedupeKey(good);
  const raw = [
    { id: 'with-error', item: good, dedupeKey: goodKey, tags: [], queuedAt: '2026-12-21T01:00:00Z', error: '  network timeout  ' },
    { id: 'blank-error', item: good, dedupeKey: goodKey, tags: [], queuedAt: '2026-12-21T01:00:00Z', error: '   ' },
    { id: 'numeric-error', item: good, dedupeKey: goodKey, tags: [], queuedAt: '2026-12-21T01:00:00Z', error: 42 },
  ];

  const cleaned = sanitizeEntries(raw);
  const withError = cleaned.find((e) => e.id === 'with-error')!;
  assert.equal(withError.error, 'network timeout');
  assert.equal(cleaned.find((e) => e.id === 'blank-error')!.error, undefined);
  assert.equal(cleaned.find((e) => e.id === 'numeric-error')!.error, undefined);
});
