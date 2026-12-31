/**
 * 弹窗逻辑：配置 Supabase / AI、登录、采集当前页、AI 摘要、上传条目。
 */
import { MemoryStorage, SupabaseClient, type StorageAdapter } from './supabase';
import {
  aiKeyInputPlaceholder,
  clearAiKey,
  loadExtensionConfig,
  saveAiKey,
  saveExtensionSettings,
  type ConfigStorage,
  type ExtensionSettings,
  type ResolvedExtensionConfig,
} from './config';
import { siteNameFromUrl, validateHttpUrl } from './url';
import { parseHtmlPreview } from './html';
import { matchAdapter } from './site_adapters';
import { callChat, buildClipPrompt, parseAiResult, type AiConfig } from './ai';
import type { PageExtract } from './content';
import { PENDING_KEY } from './background';
import { buildClipPayload } from './payload';
import { chromeQueueStore, enqueue, flushQueue, listEntries, cancelEntry } from './queue';
import {
  isBackendConfigured,
  clipButtonLabel,
  buildPreviewModel,
  parseTagsInput,
  mergeTags,
  buildQueueEntryModel,
  QUEUE_EMPTY_TEXT,
} from './popup-core';

class ChromeStorage implements StorageAdapter {
  constructor(private readonly area: any = chrome.storage.local) {}

  async get(key: string): Promise<string | null> {
    const data = await this.area.get(key);
    const value = data?.[key];
    return typeof value === 'string' ? value : null;
  }
  async set(key: string, value: string): Promise<void> {
    await this.area.set({ [key]: value });
  }
  async remove(key: string): Promise<void> {
    await this.area.remove(key);
  }
}

function createConfigStorage(): ConfigStorage {
  const sessionArea = chrome.storage?.session;
  return {
    local: new ChromeStorage(chrome.storage.local),
    // Older MV3 runtimes without storage.session use an in-memory fallback.
    // It is deliberately not persisted to chrome.storage.local.
    session: sessionArea ? new ChromeStorage(sessionArea) : new MemoryStorage(),
  };
}

const $ = (id: string) => document.getElementById(id) as HTMLInputElement | HTMLButtonElement | HTMLTextAreaElement;
const $el = (id: string) => document.getElementById(id) as HTMLElement;

async function loadConfig(storage: ConfigStorage = createConfigStorage()): Promise<ResolvedExtensionConfig> {
  return loadExtensionConfig(storage);
}

/**
 * 成功 / 失败分区展示：消息分别写入独立节点，成功不覆盖错误提示，
 * 错误信息也保留可见，直到被同类新消息替换。
 */
function setStatus(msg: string, ok = true): void {
  const el = $el(ok ? 'status-success' : 'status-error');
  el.textContent = msg;
  el.hidden = msg.trim() === '';
}

/** 后端未配置时在登录/剪藏面板上方显示引导提示；已填写则隐藏。 */
function refreshBackendWarning(cfg: ExtensionSettings): void {
  const warn = $el('backend-warning');
  if (isBackendConfigured(cfg)) {
    warn.hidden = true;
    warn.textContent = '';
  } else {
    warn.hidden = false;
    warn.textContent = '尚未配置后端：请展开下方「设置（Supabase / AI）」，填写 Supabase URL 与 Anon Key 后再登录。';
  }
}

/** 根据手动链接是否合法同步剪藏按钮文案。 */
function refreshButtonLabel(): void {
  const manualUrl = ($('manual-url') as HTMLInputElement).value;
  ($('clip-btn') as HTMLButtonElement).textContent = clipButtonLabel(manualUrl);
}

/** 在按钮上方渲染剪藏前预览（标题、站点、摘要/字数、仅网址回退标记）。 */
function renderPreview(page: PageExtract, fallbackOnly: boolean): void {
  const model = buildPreviewModel(page, fallbackOnly);
  $el('preview').hidden = false;
  $el('preview-title').textContent = model.title;
  $el('preview-host').textContent = model.host;
  $el('preview-summary').textContent = model.summary;
  $el('preview-count').textContent = model.wordCount > 0 ? `${model.wordCount} 字` : '';
  $el('preview-fallback').hidden = !model.fallbackOnly;
}

async function getActiveTab(): Promise<any> {
  const [tab] = await chrome.tabs.query({ active: true, currentWindow: true });
  return tab;
}

async function extractFromTab(): Promise<PageExtract | null> {
  // 优先读取右键菜单暂存的采集结果
  const pending = await chrome.storage.local.get(PENDING_KEY);
  if (pending[PENDING_KEY]) {
    await chrome.storage.local.remove(PENDING_KEY);
    return pending[PENDING_KEY] as PageExtract;
  }
  const tab = await getActiveTab();
  if (!tab?.id) return null;
  try {
    const res = await chrome.tabs.sendMessage(tab.id, { type: 'PICKCLIP_EXTRACT' });
    if (res?.ok) return res.page as PageExtract;
  } catch {
    return null;
  }
  return null;
}

/**
 * Fetches a manually pasted link and parses its raw HTML. MV3 host
 * permissions (`<all_urls>`) let the extension popup fetch cross-origin pages
 * without the website's CORS headers, but some hosts still block the request
 * or serve a JS-only shell; callers fall back to a URL-only page then.
 */
async function extractFromUrl(url: string): Promise<PageExtract | null> {
  try {
    const res = await fetch(url, {
      headers: {
        Accept: 'text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8',
        'Accept-Language': 'zh-CN,zh;q=0.9,en;q=0.8',
      },
    });
    if (!res.ok) return null;
    const html = await res.text();
    const preview = parseHtmlPreview(html, url);
    const adapter = matchAdapter(url);
    return {
      title: preview.title,
      siteName: preview.siteName || adapter?.label || '',
      author: preview.author,
      publishedAt: preview.publishedAt,
      favicon: preview.favicon,
      url,
      content: preview.content,
      wordCount: preview.wordCount,
      readingMinutes: preview.readingMinutes,
      platform: adapter?.id ?? '',
    };
  } catch {
    return null;
  }
}

/** URL-only fallback used when a pasted link cannot be fetched or parsed. */
function urlOnlyPage(url: string): PageExtract {
  const host = siteNameFromUrl(url);
  const adapter = matchAdapter(url);
  return {
    title: host,
    siteName: adapter?.label || host,
    author: '',
    publishedAt: '',
    favicon: '',
    url,
    content: '',
    wordCount: 0,
    readingMinutes: 0,
    platform: adapter?.id ?? '',
  };
}

/**
 * Renders the offline queue list: title/URL, retry count and retained failure
 * message per entry, with a cancel button per row; an empty queue shows a
 * dedicated status message. Rebuilt after flush, enqueue and cancel so the
 * panel always reflects the persisted store.
 */
async function renderQueue(): Promise<void> {
  const store = chromeQueueStore();
  const entries = await listEntries(store);
  const models = entries.map(buildQueueEntryModel);

  const list = $el('queue-list') as HTMLUListElement;
  const empty = $el('queue-empty');
  const count = $el('queue-count') as HTMLElement;
  count.textContent = String(models.length);
  list.replaceChildren();

  if (models.length === 0) {
    empty.textContent = QUEUE_EMPTY_TEXT;
    empty.hidden = false;
    list.hidden = true;
    return;
  }

  empty.hidden = true;
  list.hidden = false;
  for (const model of models) {
    const item = document.createElement('li');
    item.className = 'queue-item';

    const title = document.createElement('div');
    title.className = 'queue-item-title';
    title.textContent = model.title;

    const url = document.createElement('div');
    url.className = 'queue-item-url';
    url.textContent = model.host ? `${model.host} · ${model.url}` : model.url;

    const meta = document.createElement('div');
    meta.className = 'queue-item-meta';
    const retry = document.createElement('span');
    retry.className = 'queue-retry';
    retry.textContent = model.retryLabel;
    meta.appendChild(retry);
    if (model.hasError) {
      const err = document.createElement('span');
      err.className = 'queue-error';
      err.textContent = model.error;
      meta.appendChild(err);
    }

    const cancel = document.createElement('button');
    cancel.className = 'queue-cancel';
    cancel.textContent = '取消';
    cancel.addEventListener('click', async () => {
      await cancelEntry(store, model.id);
      await renderQueue();
    });

    item.append(title, url, meta, cancel);
    list.appendChild(item);
  }
}

async function main(): Promise<void> {
  const configStorage = createConfigStorage();
  const cfg = await loadConfig(configStorage);
  const storage = configStorage.local;
  const client = new SupabaseClient(
    { url: cfg.supabaseUrl, anonKey: cfg.anonKey },
    storage,
  );
  await client.restoreSession();

  // 填充配置表单
  ($('cfg-url') as HTMLInputElement).value = cfg.supabaseUrl;
  ($('cfg-anon') as HTMLInputElement).value = cfg.anonKey;
  // Never populate the secret into the DOM value. The placeholder tells the
  // user that a session-only key is active; saving an empty field preserves it.
  const aiKeyInput = $('cfg-ai-key') as HTMLInputElement;
  aiKeyInput.value = '';
  aiKeyInput.placeholder = aiKeyInputPlaceholder(Boolean(cfg.aiKey));
  ($('cfg-ai-base') as HTMLInputElement).value = cfg.aiBaseUrl;
  ($('cfg-ai-model') as HTMLInputElement).value = cfg.aiModel;

  refreshBackendWarning(cfg);
  refreshButtonLabel();
  ($('manual-url') as HTMLInputElement).addEventListener('input', refreshButtonLabel);

  const session = client.getSession();
  if (session) {
    // Replay any clips captured while signed out / offline.
    const flushed = await flushQueue(chromeQueueStore(), client);
    if (flushed.uploaded > 0) {
      setStatus(`已同步离线队列 ${flushed.uploaded} 条`, true);
    }
    ($('login-panel') as HTMLDivElement).style.display = 'none';
    ($('clip-panel') as HTMLDivElement).style.display = 'block';
    ($('whoami') as HTMLSpanElement).textContent = session.email;
  } else {
    ($('login-panel') as HTMLDivElement).style.display = 'block';
    ($('clip-panel') as HTMLDivElement).style.display = 'none';
  }

  await renderQueue();

  $('save-config').addEventListener('click', async () => {
    const next: ExtensionSettings = {
      supabaseUrl: ($('cfg-url') as HTMLInputElement).value.trim(),
      anonKey: ($('cfg-anon') as HTMLInputElement).value.trim(),
      aiBaseUrl: ($('cfg-ai-base') as HTMLInputElement).value.trim() || 'https://api.deepseek.com',
      aiModel: ($('cfg-ai-model') as HTMLInputElement).value.trim() || 'deepseek-chat',
    };
    await saveExtensionSettings(configStorage, next);
    const submittedAiKey = ($('cfg-ai-key') as HTMLInputElement).value.trim();
    if (submittedAiKey) {
      await saveAiKey(configStorage, submittedAiKey);
    }
    const resolved = await loadConfig(configStorage);
    ($('cfg-ai-key') as HTMLInputElement).value = '';
    ($('cfg-ai-key') as HTMLInputElement).placeholder =
      aiKeyInputPlaceholder(Boolean(resolved.aiKey));
    refreshBackendWarning(next);
    setStatus('配置已保存', true);
  });

  $('clear-ai-key').addEventListener('click', async () => {
    await clearAiKey(configStorage);
    const input = $('cfg-ai-key') as HTMLInputElement;
    input.value = '';
    input.placeholder = aiKeyInputPlaceholder(false);
    setStatus('已清除本次浏览器会话中的 AI API Key', true);
  });

  $('login-btn').addEventListener('click', async () => {
    const email = ($('login-email') as HTMLInputElement).value.trim();
    const password = ($('login-password') as HTMLInputElement).value;
    if (!email || !password) {
      setStatus('请输入邮箱和密码', false);
      return;
    }
    try {
      await client.signIn(email, password);
      setStatus('登录成功', true);
      location.reload();
    } catch (e) {
      setStatus(`登录失败：${(e as Error).message}`, false);
    }
  });

  $('signup-btn').addEventListener('click', async () => {
    const email = ($('login-email') as HTMLInputElement).value.trim();
    const password = ($('login-password') as HTMLInputElement).value;
    try {
      const s = await client.signUp(email, password);
      if (!s) {
        setStatus('注册成功，需确认邮件后再登录', true);
      } else {
        setStatus('注册并登录成功', true);
        location.reload();
      }
    } catch (e) {
      setStatus(`注册失败：${(e as Error).message}`, false);
    }
  });

  $('logout-btn').addEventListener('click', async () => {
    await client.signOut();
    location.reload();
  });

  $('clip-btn').addEventListener('click', async () => {
    const current = client.getSession();
    if (!current) {
      setStatus('请先登录', false);
      return;
    }
    const manualUrl = ($('manual-url') as HTMLInputElement).value.trim();
    let page: PageExtract | null = null;
    if (manualUrl) {
      const url = validateHttpUrl(manualUrl);
      if (!url) {
        setStatus('链接格式无效，请输入 http(s) 网址', false);
        return;
      }
      page = await extractFromUrl(url);
      if (!page) {
        // Some hosts still block cross-origin fetch or render only via JS;
        // keep the URL itself rather than dropping the clip.
        page = urlOnlyPage(url);
        renderPreview(page, true);
        setStatus('未能抓取页面正文（可能受跨域或页面脚本限制），已仅保存网址', false);
      } else {
        renderPreview(page, false);
      }
    } else {
      page = await extractFromTab();
      if (!page) {
        setStatus('未能采集当前页面（可能是浏览器内部页面）', false);
        return;
      }
      renderPreview(page, false);
    }
    setStatus('正在整理…', true);

    // 可选 AI 摘要 / 分类 / 标签（每次剪藏重新读取配置，避免保存后未生效）
    const freshCfg = await loadConfig(configStorage);
    let summary = '';
    let category = '';
    let tags: string[] = [];
    if (freshCfg.aiKey) {
      const aiCfg: AiConfig = { apiKey: freshCfg.aiKey, baseUrl: freshCfg.aiBaseUrl, model: freshCfg.aiModel };
      const raw = await callChat(aiCfg, buildClipPrompt(page.title, page.content));
      const parsed = raw ? parseAiResult(raw) : null;
      if (parsed) {
        summary = parsed.summary;
        category = parsed.category;
        tags = parsed.tags;
      }
    }

    const manualTags = parseTagsInput(($('manual-tags') as HTMLInputElement).value);
    const allTags = mergeTags(tags, manualTags);
    const enrichment = freshCfg.aiKey ? { summary, category } : null;
    const built = await buildClipPayload(page, allTags, enrichment, crypto.randomUUID());
    const queueStore = chromeQueueStore();

    if (!client.getSession()) {
      // Signed out: stage in the persistent offline queue instead of dropping.
      await enqueue(queueStore, built.item, built.tags);
      await renderQueue();
      setStatus('已加入离线队列，登录后自动同步', true);
      return;
    }

    try {
      await client.upsertItem(built.item);
      await client.syncTags(built.item.id, built.tags);
      setStatus(`已剪藏：${page.title.slice(0, 30)}`, true);
    } catch (e) {
      // Network failure / remote rejection: keep the clip queued for retry.
      await enqueue(queueStore, built.item, built.tags);
      await renderQueue();
      setStatus(`上传失败，已转入离线队列：${(e as Error).message}`, false);
    }
  });
}

main().catch((e) => setStatus(String(e), false));
