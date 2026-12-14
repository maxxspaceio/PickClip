import { test } from 'node:test';
import assert from 'node:assert/strict';
import { reconcileNames, normalizeNames } from '../src/reconcile';

test('normalizeNames trims, dedups and drops blanks', () => {
  assert.deepEqual(normalizeNames([' AI ', 'AI', '', ' 论文 ']), ['AI', '论文']);
});

test('reconcileNames reuses existing ids and lists missing', () => {
  const plan = reconcileNames(
    ['AI', '论文', '新标签'],
    [
      { id: 't1', name: 'AI' },
      { id: 't2', name: '论文' },
    ],
  );
  assert.deepEqual(plan.missing, ['新标签']);
  assert.equal(plan.nameToId['AI'], 't1');
  assert.equal(plan.nameToId['论文'], 't2');
});

test('reconcileNames dedups desired names', () => {
  const plan = reconcileNames(['AI', 'AI', 'AI'], []);
  assert.deepEqual(plan.missing, ['AI']);
});
