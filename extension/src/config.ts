/**
 * Extension configuration storage.
 *
 * Non-secret backend/AI settings live in `chrome.storage.local`. The AI API
 * key is intentionally kept in a separate session-only area and is never
 * written into the persistent config object. A legacy key found in local
 * storage is migrated once and then removed from the persistent row.
 */
import type { StorageAdapter } from './supabase';

export const CONFIG_KEY = 'pickclip.config';
export const AI_KEY_SESSION_KEY = 'pickclip.aiKey';

/** Persistent settings; this type must never contain the AI API key. */
export interface ExtensionSettings {
  supabaseUrl: string;
  anonKey: string;
  aiBaseUrl: string;
  aiModel: string;
}

/** Resolved configuration used by the popup and clip flow. */
export interface ResolvedExtensionConfig extends ExtensionSettings {
  /** Loaded from session storage (or a one-time legacy local migration). */
  aiKey: string;
}

export interface ConfigStorage {
  local: StorageAdapter;
  session: StorageAdapter;
}

const DEFAULT_AI_BASE_URL = 'https://api.deepseek.com';
const DEFAULT_AI_MODEL = 'deepseek-chat';

export function normalizeExtensionSettings(raw: unknown): ExtensionSettings {
  const cfg = (raw ?? {}) as Partial<ExtensionSettings>;
  return {
    supabaseUrl: typeof cfg.supabaseUrl === 'string' ? cfg.supabaseUrl.trim() : '',
    anonKey: typeof cfg.anonKey === 'string' ? cfg.anonKey.trim() : '',
    aiBaseUrl:
      typeof cfg.aiBaseUrl === 'string' && cfg.aiBaseUrl.trim()
        ? cfg.aiBaseUrl.trim()
        : DEFAULT_AI_BASE_URL,
    aiModel:
      typeof cfg.aiModel === 'string' && cfg.aiModel.trim()
        ? cfg.aiModel.trim()
        : DEFAULT_AI_MODEL,
  };
}

/**
 * Loads non-secret settings and the session-only AI key.
 *
 * Old builds stored `aiKey` alongside backend settings in local storage.
 * When such a legacy value exists, move it into session storage and rewrite
 * the local config without the secret. If a session key already exists, it
 * takes precedence and the legacy local copy is removed.
 */
export async function loadExtensionConfig(
  storage: ConfigStorage,
): Promise<ResolvedExtensionConfig> {
  const localRaw = await storage.local.get(CONFIG_KEY);
  let parsed: unknown = {};
  if (localRaw) {
    try {
      parsed = JSON.parse(localRaw);
    } catch {
      parsed = {};
    }
  }

  const settings = normalizeExtensionSettings(parsed);
  const legacy =
    typeof parsed === 'object' &&
    parsed !== null &&
    'aiKey' in parsed &&
    typeof (parsed as { aiKey: unknown }).aiKey === 'string'
      ? ((parsed as { aiKey: string }).aiKey ?? '').trim()
      : '';
  const sessionKey = (await storage.session.get(AI_KEY_SESSION_KEY))?.trim() ?? '';
  const aiKey = sessionKey || legacy;

  if (legacy && !sessionKey) {
    await storage.session.set(AI_KEY_SESSION_KEY, legacy);
  }

  if (legacy || (parsed !== null && typeof parsed === 'object' && 'aiKey' in parsed)) {
    await storage.local.set(CONFIG_KEY, JSON.stringify(settings));
  }

  return { ...settings, aiKey };
}

/** Persists only non-secret settings. Existing session AI key is untouched. */
export async function saveExtensionSettings(
  storage: ConfigStorage,
  settings: ExtensionSettings,
): Promise<ExtensionSettings> {
  const normalized = normalizeExtensionSettings(settings);
  await storage.local.set(CONFIG_KEY, JSON.stringify(normalized));
  return normalized;
}

export async function saveAiKey(storage: ConfigStorage, apiKey: string): Promise<void> {
  const key = apiKey.trim();
  if (!key) return;
  await storage.session.set(AI_KEY_SESSION_KEY, key);
}

export async function clearAiKey(storage: ConfigStorage): Promise<void> {
  await storage.session.remove(AI_KEY_SESSION_KEY);
}

/** Placeholder text avoids rendering the stored secret into the input value. */
export function aiKeyInputPlaceholder(hasStoredKey: boolean): string {
  return hasStoredKey
    ? '已保存在本次浏览器会话；留空保存不会修改'
    : 'OpenAI 兼容 Key';
}
