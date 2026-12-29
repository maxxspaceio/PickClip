import { test } from 'node:test';
import assert from 'node:assert/strict';
import { canonicalizeUrl, siteNameFromUrl, contentHash, ensureScheme, validateHttpUrl } from '../src/url';

test('canonicalizeUrl strips tracking params and fragment', () => {
  const out = canonicalizeUrl(
    'https://example.com/article?utm_source=wechat&utm_medium=share&id=42#section',
  );
  assert.equal(out, 'https://example.com/article?id=42');
});

test('canonicalizeUrl removes trailing slash and lowercases host', () => {
  assert.equal(canonicalizeUrl('https://Example.COM/path/'), 'https://example.com/path');
});

test('canonicalizeUrl keeps non-tracking params', () => {
  const out = canonicalizeUrl('https://example.com/search?q=hello&page=2');
  assert.equal(out, 'https://example.com/search?page=2&q=hello');
});

test('canonicalizeUrl sorts params so reordered params share one URL', () => {
  const a = canonicalizeUrl('https://example.com/search?q=hello&page=2&sort=date');
  const b = canonicalizeUrl('https://example.com/search?sort=date&page=2&q=hello');
  assert.equal(a, b);
  assert.equal(a, 'https://example.com/search?page=2&q=hello&sort=date');
});

test('canonicalizeUrl tolerates invalid input', () => {
  assert.equal(canonicalizeUrl('not-a-url'), 'not-a-url');
});

test('siteNameFromUrl strips www', () => {
  assert.equal(siteNameFromUrl('https://www.news.example.com/a'), 'news.example.com');
});

test('contentHash is deterministic and stable', async () => {
  const a = await contentHash('hello world');
  const b = await contentHash('hello world');
  assert.equal(a, b);
  assert.notEqual(a, await contentHash('hello world!'));
  assert.equal(await contentHash(''), '');
});

test('ensureScheme completes scheme-less and protocol-relative URLs', () => {
  assert.equal(ensureScheme('example.com/a'), 'https://example.com/a');
  assert.equal(ensureScheme('//example.com/p'), 'https://example.com/p');
  assert.equal(ensureScheme('https://example.com/b'), 'https://example.com/b');
});

test('validateHttpUrl accepts http(s) and rejects other schemes', () => {
  assert.equal(validateHttpUrl('example.com/x'), 'https://example.com/x');
  assert.equal(validateHttpUrl('https://example.com/x'), 'https://example.com/x');
  assert.equal(validateHttpUrl('mailto:a@example.com'), null);
  assert.equal(validateHttpUrl('javascript:alert(1)'), null);
  assert.equal(validateHttpUrl(''), null);
});
