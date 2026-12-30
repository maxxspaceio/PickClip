import { test } from 'node:test';
import assert from 'node:assert/strict';
import {
  isBackendConfigured,
  clipButtonLabel,
  truncateSummary,
  buildPreviewModel,
  parseTagsInput,
  mergeTags,
  normalizeTagList,
} from '../src/popup-core';
import type { PageExtract } from '../src/content';

function makePage(overrides: Partial<PageExtract> = {}): PageExtract {
  return {
    title: '示例文章',
    siteName: 'example.com',
    author: '',
    publishedAt: '',
    favicon: '',
    url: 'https://example.com/article',
    content: '这是正文第一段。这是正文第二段。',
    wordCount: 12,
    readingMinutes: 1,
    platform: '',
    ...overrides,
  };
}

test('isBackendConfigured requires both URL and anon key', () => {
  assert.equal(
    isBackendConfigured({ supabaseUrl: 'https://x.supabase.co', anonKey: 'key' }),
    true,
  );
  assert.equal(isBackendConfigured({ supabaseUrl: '', anonKey: 'key' }), false);
  assert.equal(isBackendConfigured({ supabaseUrl: 'https://x.supabase.co', anonKey: '' }), false);
  assert.equal(isBackendConfigured({ supabaseUrl: '   ', anonKey: '  ' }), false);
});

test('clipButtonLabel switches on a valid http(s) link', () => {
  assert.equal(clipButtonLabel('https://example.com/a'), '剪藏此链接');
  assert.equal(clipButtonLabel('http://example.com/a'), '剪藏此链接');
  assert.equal(clipButtonLabel('example.com/a'), '剪藏此链接');
  assert.equal(clipButtonLabel(''), '剪藏当前页');
  assert.equal(clipButtonLabel('   '), '剪藏当前页');
  assert.equal(clipButtonLabel('mailto:a@example.com'), '剪藏当前页');
  assert.equal(clipButtonLabel('javascript:alert(1)'), '剪藏当前页');
});

test('truncateSummary collapses whitespace and truncates with ellipsis', () => {
  assert.equal(truncateSummary('短正文'), '短正文');
  assert.equal(truncateSummary('  多  空格\t换行  文本  '), '多 空格 换行 文本');
  const long = '字'.repeat(200);
  const out = truncateSummary(long, 50);
  assert.equal(out.length, 51);
  assert.ok(/…$/.test(out));
  assert.equal(truncateSummary('', 50), '');
});

test('buildPreviewModel fills title/host/summary from page', () => {
  const model = buildPreviewModel(makePage(), false);
  assert.equal(model.title, '示例文章');
  assert.equal(model.host, 'example.com');
  assert.equal(model.summary, '这是正文第一段。这是正文第二段。');
  assert.equal(model.wordCount, 12);
  assert.equal(model.fallbackOnly, false);
});

test('buildPreviewModel falls back title to host and marks fallback state', () => {
  const fallback = makePage({ title: '', siteName: '', content: '', wordCount: 0 });
  const model = buildPreviewModel(fallback, true);
  assert.equal(model.title, 'example.com');
  assert.equal(model.host, 'example.com');
  assert.ok(/未能抓取页面正文/.test(model.summary));
  assert.equal(model.fallbackOnly, true);
});

test('parseTagsInput splits on comma, Chinese comma, enumeration mark and semicolons', () => {
  assert.deepEqual(parseTagsInput('AI, 数据库，前端；后端；移动、DevOps'), [
    'AI',
    '数据库',
    '前端',
    '后端',
    '移动',
    'DevOps',
  ]);
});

test('parseTagsInput trims whitespace, drops blanks and preserves order', () => {
  assert.deepEqual(parseTagsInput('  阅读 , ,  ,\t 笔记 、'), ['阅读', '笔记']);
  assert.deepEqual(parseTagsInput(''), []);
  assert.deepEqual(parseTagsInput('   '), []);
});

test('normalizeTagList de-duplicates exact and case-insensitively, keeping the first spelling', () => {
  assert.deepEqual(normalizeTagList(['AI', 'ai', 'Ai', '笔记', '笔记']), ['AI', '笔记']);
});

test('mergeTags keeps AI tag order and spelling, suppressing manual case-insensitive duplicates', () => {
  const merged = mergeTags(['AI', '笔记'], ['ai', '数据库', '笔记']);
  assert.deepEqual(merged, ['AI', '笔记', '数据库']);
});

test('mergeTags drops blank manual tags and returns manual tags alone when AI list is empty', () => {
  assert.deepEqual(mergeTags([], ['  ', '前端', '前端']), ['前端']);
  assert.deepEqual(mergeTags(['阅读'], []), ['阅读']);
});
