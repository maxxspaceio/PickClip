import { test } from 'node:test';
import assert from 'node:assert/strict';
import { SupabaseClient, MemoryStorage, type ClipPayload } from '../src/supabase';

function mockFetch(handler: (url: string, init: RequestInit) => { status: number; body: unknown }) {
  const calls: { url: string; method: string; body: unknown }[] = [];
  const fetchImpl = async (input: RequestInfo | URL, init?: RequestInit) => {
    const url = String(input);
    const method = init?.method ?? 'GET';
    let body: unknown = null;
    if (init?.body) {
      try {
        body = JSON.parse(init.body as string);
      } catch {
        body = init.body;
      }
    }
    calls.push({ url, method, body });
    const res = handler(url, init ?? {});
    return new Response(JSON.stringify(res.body), { status: res.status, headers: { 'Content-Type': 'application/json' } });
  };
  return { fetchImpl, calls };
}

const sampleItem: ClipPayload = {
  id: 'item-1',
  canonical_url: 'https://example.com/a',
  url: 'https://example.com/a',
  title: '测试文章',
  clipped_at: '2026-12-14T01:00:00Z',
  content: '正文',
  revision: 1,
  device_source: 'extension',
};

test('signIn stores session and upsertItem posts to items', async () => {
  const { fetchImpl, calls } = mockFetch((url) => {
    if (url.includes('/auth/v1/token')) {
      return {
        status: 200,
        body: { access_token: 'at', refresh_token: 'rt', user: { id: 'u1', email: 'a@b.com' } },
      };
    }
    if (url.includes('/rest/v1/items')) return { status: 200, body: [] };
    return { status: 200, body: [] };
  });
  const client = new SupabaseClient(
    { url: 'https://x.supabase.co', anonKey: 'anon', fetchImpl },
    new MemoryStorage(),
  );
  const s = await client.signIn('a@b.com', 'pw');
  assert.equal(s.userId, 'u1');
  await client.upsertItem(sampleItem);
  const upsert = calls.find((c) => c.url.includes('/rest/v1/items') && c.method === 'POST');
  assert.ok(upsert);
  assert.equal((upsert!.body as ClipPayload).title, '测试文章');
});

test('syncTags reuses existing tag and inserts missing', async () => {
  const { fetchImpl, calls } = mockFetch((url) => {
    if (url.includes('/auth/v1/token')) {
      return {
        status: 200,
        body: { access_token: 'at', refresh_token: 'rt', user: { id: 'u1', email: 'a@b.com' } },
      };
    }
    if (url.includes('/rest/v1/tags?select')) {
      return { status: 200, body: [{ id: 't-existing', name: 'AI' }] };
    }
    if (url.includes('/rest/v1/tags') && !url.includes('select')) {
      return { status: 201, body: [{ id: 't-new', name: '论文' }] };
    }
    return { status: 200, body: [] };
  });
  const client = new SupabaseClient(
    { url: 'https://x.supabase.co', anonKey: 'anon', fetchImpl },
    new MemoryStorage(),
  );
  await client.signIn('a@b.com', 'pw');
  await client.syncTags('item-1', ['AI', '论文']);

  // 先删旧链接
  assert.ok(calls.some((c) => c.url.includes('/item_tags') && c.method === 'DELETE'));
  // 缺失的「论文」被插入
  const tagInsert = calls.find((c) => c.url.includes('/rest/v1/tags') && c.method === 'POST');
  assert.deepEqual((tagInsert!.body as any).name, '论文');
  // 链接写入：AI 复用 t-existing，论文用 t-new
  const linkInsert = calls.find((c) => c.url.includes('/item_tags') && c.method === 'POST');
  const links = linkInsert!.body as any[];
  const byTag = Object.fromEntries(links.map((l) => [l.tag_id, l]));
  assert.ok(byTag['t-existing']);
  assert.ok(byTag['t-new']);
  assert.equal(byTag['t-existing'].source, 'auto');
});

test('signOut clears session', async () => {
  const { fetchImpl } = mockFetch((url) => {
    if (url.includes('/auth/v1/token')) {
      return {
        status: 200,
        body: { access_token: 'at', refresh_token: 'rt', user: { id: 'u1', email: 'a@b.com' } },
      };
    }
    return { status: 200, body: [] };
  });
  const storage = new MemoryStorage();
  const client = new SupabaseClient(
    { url: 'https://x.supabase.co', anonKey: 'anon', fetchImpl },
    storage,
  );
  await client.signIn('a@b.com', 'pw');
  assert.ok(client.getSession());
  await client.signOut();
  assert.equal(client.getSession(), null);
  assert.equal(await storage.get('weaveclip.session'), null);
});

test('upsertItem rejects when the server returns an error status', async () => {
  const fetchImpl = async () =>
    new Response(JSON.stringify({}), { status: 500 });
  const client = new SupabaseClient(
    { url: 'https://x.supabase.co', anonKey: 'anon', fetchImpl },
    new MemoryStorage(),
  );
  let thrown: unknown;
  try {
    await client.upsertItem(sampleItem);
  } catch (e) {
    thrown = e;
  }
  assert.ok(thrown instanceof Error);
  assert.ok(/上传条目失败：500/.test((thrown as Error).message));
});

test('syncTags rejects when the link write fails', async () => {
  const fetchImpl = async (input: RequestInfo | URL, init?: RequestInit) => {
    const url = String(input);
    if (url.includes('/auth/v1/token')) {
      return new Response(
        JSON.stringify({ access_token: 'at', refresh_token: 'rt', user: { id: 'u1', email: 'a@b.com' } }),
        { status: 200 },
      );
    }
    if (url.includes('/item_tags') && init?.method === 'POST') {
      return new Response(JSON.stringify({}), { status: 500 });
    }
    return new Response(JSON.stringify([]), { status: 200 });
  };
  const client = new SupabaseClient(
    { url: 'https://x.supabase.co', anonKey: 'anon', fetchImpl },
    new MemoryStorage(),
  );
  await client.signIn('a@b.com', 'pw');
  let thrown: unknown;
  try {
    await client.syncTags('item-1', ['AI']);
  } catch (e) {
    thrown = e;
  }
  assert.ok(thrown instanceof Error);
  assert.ok(/保存名称链接失败：500/.test((thrown as Error).message));
});
