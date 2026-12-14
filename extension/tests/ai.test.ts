import { test } from 'node:test';
import assert from 'node:assert/strict';
import { parseAiResult, buildClipPrompt } from '../src/ai';

test('parseAiResult extracts fenced JSON', () => {
  const raw = '```json\n{"summary":"摘要","category":"AI/大模型","tags":["大模型","论文"]}\n```';
  const r = parseAiResult(raw);
  assert.ok(r);
  assert.equal(r!.summary, '摘要');
  assert.equal(r!.category, 'AI/大模型');
  assert.deepEqual(r!.tags, ['大模型', '论文']);
});

test('parseAiResult tolerates surrounding text', () => {
  const raw = '好的，结果如下：{"summary":"s","category":"c","tags":["t"]} 以上。';
  const r = parseAiResult(raw);
  assert.ok(r);
  assert.equal(r!.summary, 's');
});

test('parseAiResult returns null on garbage', () => {
  assert.equal(parseAiResult('没有 JSON'), null);
  assert.equal(parseAiResult(''), null);
});

test('buildClipPrompt includes title and body', () => {
  const p = buildClipPrompt('测试标题', '正文内容');
  assert.ok(p.includes('测试标题'));
  assert.ok(p.includes('正文内容'));
  assert.ok(p.includes('summary'));
});
