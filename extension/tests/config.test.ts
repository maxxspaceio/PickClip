import { test } from 'node:test';
import assert from 'node:assert/strict';
import {
  AI_KEY_SESSION_KEY,
  CONFIG_KEY,
  aiKeyInputPlaceholder,
  clearAiKey,
  loadExtensionConfig,
  normalizeExtensionSettings,
  saveAiKey,
  saveExtensionSettings,
  type ConfigStorage,
} from '../src/config';
import type { StorageAdapter } from '../src/supabase';

class MemoryStorage implements StorageAdapter {
  private readonly values = new Map<string, string>();

  async get(key: string): Promise<string | null> {
    return this.values.get(key) ?? null;
  }

  async set(key: string, value: string): Promise<void> {
    this.values.set(key, value);
  }

  async remove(key: string): Promise<void> {
    this.values.delete(key);
  }

  raw(key: string): string | undefined {
    return this.values.get(key);
  }
}

function createStorage(): {
  local: MemoryStorage;
  session: MemoryStorage;
  config: ConfigStorage;
} {
  const local = new MemoryStorage();
  const session = new MemoryStorage();
  return { local, session, config: { local, session } };
}

test('normalizeExtensionSettings applies defaults and trims values', () => {
  assert.deepEqual(normalizeExtensionSettings({
    supabaseUrl: ' https://example.supabase.co ',
    anonKey: 'anon',
  }), {
    supabaseUrl: 'https://example.supabase.co',
    anonKey: 'anon',
    aiBaseUrl: 'https://api.deepseek.com',
    aiModel: 'deepseek-chat',
  });
});

test('loadExtensionConfig keeps AI key in session storage and never returns it from local config', async () => {
  const { local, session, config } = createStorage();
  await local.set(CONFIG_KEY, JSON.stringify({
    supabaseUrl: 'https://example.supabase.co',
    anonKey: 'anon',
    aiKey: 'legacy-secret',
    aiBaseUrl: 'https://api.example.com',
    aiModel: 'test-model',
  }));

  const cfg = await loadExtensionConfig(config);

  assert.equal(cfg.aiKey, 'legacy-secret');
  assert.equal(await session.get(AI_KEY_SESSION_KEY), 'legacy-secret');
  const persisted = JSON.parse((await local.get(CONFIG_KEY)) ?? '{}');
  assert.equal('aiKey' in persisted, false);
  assert.equal(persisted.aiBaseUrl, 'https://api.example.com');
});

test('loadExtensionConfig prefers an existing session key and removes a legacy local key', async () => {
  const { local, session, config } = createStorage();
  await local.set(CONFIG_KEY, JSON.stringify({ aiKey: 'legacy-secret' }));
  await session.set(AI_KEY_SESSION_KEY, 'current-session-secret');

  const cfg = await loadExtensionConfig(config);

  assert.equal(cfg.aiKey, 'current-session-secret');
  const persisted = JSON.parse((await local.get(CONFIG_KEY)) ?? '{}');
  assert.equal('aiKey' in persisted, false);
  assert.equal(await session.get(AI_KEY_SESSION_KEY), 'current-session-secret');
});

test('saveExtensionSettings persists non-secret fields without adding an AI key', async () => {
  const { local, config } = createStorage();

  await saveExtensionSettings(config, {
    supabaseUrl: 'https://example.supabase.co',
    anonKey: 'anon',
    aiBaseUrl: 'https://api.example.com',
    aiModel: 'model-x',
  });

  const raw = await local.get(CONFIG_KEY);
  assert.ok(raw);
  const persisted = JSON.parse(raw as string);
  assert.deepEqual(persisted, {
    supabaseUrl: 'https://example.supabase.co',
    anonKey: 'anon',
    aiBaseUrl: 'https://api.example.com',
    aiModel: 'model-x',
  });
  assert.equal('aiKey' in persisted, false);
});

test('saveAiKey ignores blank values and clearAiKey removes only session secret', async () => {
  const { local, session, config } = createStorage();
  await local.set(CONFIG_KEY, JSON.stringify({ anonKey: 'anon' }));
  await saveAiKey(config, '  secret  ');
  assert.equal(await session.get(AI_KEY_SESSION_KEY), 'secret');

  await saveAiKey(config, '   ');
  assert.equal(await session.get(AI_KEY_SESSION_KEY), 'secret');

  await clearAiKey(config);
  assert.equal(await session.get(AI_KEY_SESSION_KEY), null);
  assert.equal(await local.get(CONFIG_KEY), JSON.stringify({ anonKey: 'anon' }));
});

test('aiKeyInputPlaceholder distinguishes stored and absent keys without exposing the value', () => {
  assert.equal(aiKeyInputPlaceholder(false), 'OpenAI 兼容 Key');
  assert.ok(/已保存/.test(aiKeyInputPlaceholder(true)));
  assert.ok(!/secret/.test(aiKeyInputPlaceholder(true)));
});
