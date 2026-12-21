/**
 * Supabase REST 客户端（fetch 实现，无第三方依赖）。
 * 与 Flutter 端 SupabaseItemsApi 行为对齐：
 * 登录/注册、条目 upsert、标签与集合链接对账、软删除墓碑。
 *
 * 会话持久化通过 StorageAdapter 注入（chrome.storage.local 或内存兜底），
 * 便于 Node 单测。
 */

import { reconcileNames, type ExistingName } from './reconcile';

export interface SupabaseConfig {
  url: string; // 如 https://xxxx.supabase.co
  anonKey: string;
  fetchImpl?: typeof fetch;
}

export interface Session {
  accessToken: string;
  refreshToken: string;
  userId: string;
  email: string;
}

export interface ClipPayload {
  id: string;
  canonical_url: string;
  url: string;
  content_hash?: string;
  title: string;
  site_name?: string;
  site_favicon?: string;
  author?: string;
  published_at?: string;
  clipped_at: string;
  content?: string;
  excerpt?: string;
  category_path?: string;
  language?: string;
  word_count?: number;
  reading_minutes?: number;
  metadata?: Record<string, unknown>;
  revision: number;
  device_source: string;
}

export interface StorageAdapter {
  get(key: string): Promise<string | null>;
  set(key: string, value: string): Promise<void>;
  remove(key: string): Promise<void>;
}

const SESSION_KEY = 'weaveclip.session';

export class MemoryStorage implements StorageAdapter {
  private store = new Map<string, string>();
  async get(key: string): Promise<string | null> {
    return this.store.has(key) ? this.store.get(key)! : null;
  }
  async set(key: string, value: string): Promise<void> {
    this.store.set(key, value);
  }
  async remove(key: string): Promise<void> {
    this.store.delete(key);
  }
}

export class SupabaseClient {
  private cfg: SupabaseConfig;
  private fetchImpl: typeof fetch;
  private storage: StorageAdapter;
  private session: Session | null = null;

  constructor(cfg: SupabaseConfig, storage: StorageAdapter = new MemoryStorage()) {
    this.cfg = cfg;
    this.fetchImpl = cfg.fetchImpl ?? fetch;
    this.storage = storage;
  }

  private get base(): string {
    return this.cfg.url.replace(/\/$/, '');
  }

  private headers(auth = true): Record<string, string> {
    const h: Record<string, string> = {
      'Content-Type': 'application/json',
      apikey: this.cfg.anonKey,
    };
    if (auth && this.session) {
      h.Authorization = `Bearer ${this.session.accessToken}`;
    }
    return h;
  }

  async restoreSession(): Promise<Session | null> {
    const raw = await this.storage.get(SESSION_KEY);
    if (!raw) return null;
    try {
      this.session = JSON.parse(raw) as Session;
      return this.session;
    } catch {
      this.session = null;
      return null;
    }
  }

  getSession(): Session | null {
    return this.session;
  }

  async signIn(email: string, password: string): Promise<Session> {
    const res = await this.fetchImpl(`${this.base}/auth/v1/token?grant_type=password`, {
      method: 'POST',
      headers: this.headers(false),
      body: JSON.stringify({ email, password }),
    });
    if (!res.ok) throw new Error(`登录失败：${res.status}`);
    const data = await res.json();
    this.session = {
      accessToken: data.access_token,
      refreshToken: data.refresh_token,
      userId: data.user?.id ?? '',
      email: data.user?.email ?? email,
    };
    await this.storage.set(SESSION_KEY, JSON.stringify(this.session));
    return this.session;
  }

  async signUp(email: string, password: string): Promise<Session | null> {
    const res = await this.fetchImpl(`${this.base}/auth/v1/signup`, {
      method: 'POST',
      headers: this.headers(false),
      body: JSON.stringify({ email, password }),
    });
    if (!res.ok) throw new Error(`注册失败：${res.status}`);
    const data = await res.json();
    if (!data.access_token) return null; // 邮箱确认开启时无会话
    this.session = {
      accessToken: data.access_token,
      refreshToken: data.refresh_token,
      userId: data.user?.id ?? '',
      email: data.user?.email ?? email,
    };
    await this.storage.set(SESSION_KEY, JSON.stringify(this.session));
    return this.session;
  }

  async signOut(): Promise<void> {
    this.session = null;
    await this.storage.remove(SESSION_KEY);
  }

  /** 插入或更新条目（on_conflict=id 合并）。 */
  async upsertItem(item: ClipPayload): Promise<void> {
    const res = await this.fetchImpl(`${this.base}/rest/v1/items?on_conflict=id`, {
      method: 'POST',
      headers: { ...this.headers(), Prefer: 'resolution=merge-duplicates' },
      body: JSON.stringify(item),
    });
    await this._check(res, '上传条目');
  }

  /** 软删除墓碑。 */
  async tombstone(itemId: string): Promise<void> {
    const res = await this.fetchImpl(`${this.base}/rest/v1/items?id=eq.${itemId}`, {
      method: 'PATCH',
      headers: this.headers(),
      body: JSON.stringify({ deleted_at: new Date().toISOString() }),
    });
    await this._check(res, '删除条目');
  }

  /** 响应非 2xx 时抛出，便于调用方把服务端失败显示为错误提示。 */
  private async _check(res: Response, action: string): Promise<void> {
    if (!res.ok) throw new Error(`${action}失败：${res.status}`);
  }

  /** 对账标签：缺失的插入，再替换 item_tags 链接。 */
  async syncTags(itemId: string, names: string[]): Promise<void> {
    await this.reconcileLinks('tags', 'item_tags', itemId, names, 'auto');
  }

  /** 对账集合：缺失的插入，再替换 item_collections 链接。 */
  async syncCollections(itemId: string, names: string[]): Promise<void> {
    await this.reconcileLinks('collections', 'item_collections', itemId, names, 'manual');
  }

  private async reconcileLinks(
    table: 'tags' | 'collections',
    linkTable: 'item_tags' | 'item_collections',
    itemId: string,
    names: string[],
    source: string,
  ): Promise<void> {
    if (!this.session) throw new Error('未登录');
    const desired = names.map((n) => n.trim()).filter(Boolean);
    // 先删旧链接
    const oldRes = await this.fetchImpl(`${this.base}/rest/v1/${linkTable}?item_id=eq.${itemId}`, {
      method: 'DELETE',
      headers: this.headers(),
    });
    await this._check(oldRes, '清除旧链接');
    if (desired.length === 0) return;

    const existingRes = await this.fetchImpl(
      `${this.base}/rest/v1/${table}?select=id,name`,
      { headers: this.headers() },
    );
    await this._check(existingRes, '读取名称列表');
    const existing = (await existingRes.json()) as ExistingName[];
    const plan = reconcileNames(desired, existing);
    const nameToId = { ...plan.nameToId };

    for (const name of plan.missing) {
      const inserted = await this.fetchImpl(`${this.base}/rest/v1/${table}`, {
        method: 'POST',
        headers: { ...this.headers(), Prefer: 'return=representation' },
        body: JSON.stringify(
          table === 'tags'
            ? { user_id: this.session.userId, name, is_auto: true }
            : { user_id: this.session.userId, name, path: name },
        ),
      });
      await this._check(inserted, '新建名称');
      const rows = await inserted.json();
      if (Array.isArray(rows) && rows[0]?.id) nameToId[name] = rows[0].id;
    }

    const links = desired.map((name) => ({
      item_id: itemId,
      [table === 'tags' ? 'tag_id' : 'collection_id']: nameToId[name],
      source,
    }));
    const linkRes = await this.fetchImpl(`${this.base}/rest/v1/${linkTable}`, {
      method: 'POST',
      headers: this.headers(),
      body: JSON.stringify(links),
    });
    await this._check(linkRes, '保存名称链接');
  }
}
