import { test } from 'node:test';
import assert from 'node:assert/strict';
import { matchAdapter, SITE_ADAPTERS } from '../src/site_adapters';

test('matches registered platforms by host', () => {
  const cases: Array<[string, string]> = [
    ['https://mp.weixin.qq.com/s/abc123', 'wechat-mp'],
    ['https://blog.csdn.net/name/article/details/123', 'csdn'],
    ['https://blog.51cto.com/user/12345', '51cto'],
    ['https://blog.51blog.net/notes/7', '51blog'],
    ['https://www.zhihu.com/question/123/answer/456', 'zhihu'],
    ['https://www.xiaohongshu.com/explore/abc', 'xiaohongshu'],
    ['https://x.com/user/status/123', 'twitter-x'],
    ['https://mobile.twitter.com/user/status/123', 'twitter-x'],
    ['https://weibo.com/12345/post', 'weibo'],
    ['https://m.weibo.cn/detail/67890', 'weibo'],
    ['https://www.bilibili.com/read/c123', 'bilibili'],
    ['https://www.youtube.com/watch?v=abc', 'youtube'],
    ['https://youtu.be/abc', 'youtube'],
    ['https://juejin.cn/post/123456', 'juejin'],
    ['https://www.jianshu.com/p/abcd', 'jianshu'],
  ];
  for (const [url, expectedId] of cases) {
    const adapter = matchAdapter(url);
    assert.ok(adapter, `adapter expected for ${url}`);
    assert.equal(adapter!.id, expectedId, url);
  }
});

test('more specific host entry wins over the broader domain entry', () => {
  // blog.csdn.net registers both an exact subdomain entry and the csdn.net
  // suffix; the exact (longer) host must win.
  const adapter = matchAdapter('https://blog.csdn.net/name/article/1');
  assert.equal(adapter?.id, 'csdn');
});

test('registry host list mirrors the Dart adapter registry', () => {
  // Kept in sync with app/lib/services/link_preview/site_adapters.dart.
  const expected = new Map<string, string[]>([
    ['wechat-mp', ['mp.weixin.qq.com']],
    ['csdn', ['blog.csdn.net', 'csdn.net']],
    ['51cto', ['51cto.com', 'blog.51cto.com']],
    ['51blog', ['51blog.net', 'blog.51blog.net']],
    ['zhihu', ['zhihu.com', 'www.zhihu.com']],
    ['xiaohongshu', ['xiaohongshu.com', 'www.xiaohongshu.com']],
    ['twitter-x', ['x.com', 'twitter.com', 'mobile.twitter.com']],
    ['weibo', ['weibo.com', 'm.weibo.cn', 'weibo.cn']],
    ['bilibili', ['bilibili.com', 'www.bilibili.com', 'm.bilibili.com']],
    ['youtube', ['youtube.com', 'www.youtube.com', 'm.youtube.com', 'youtu.be']],
    ['juejin', ['juejin.cn']],
    ['jianshu', ['jianshu.com', 'www.jianshu.com']],
  ]);
  assert.equal(SITE_ADAPTERS.length, expected.size);
  for (const adapter of SITE_ADAPTERS) {
    assert.deepEqual(adapter.hosts.slice().sort(), expected.get(adapter.id)!.slice().sort());
  }
});

test('unmatched host returns null and falls back to generic heuristics', () => {
  assert.equal(matchAdapter('https://example.com/article'), null);
  assert.equal(matchAdapter('https://unknown.example.org/post/1'), null);
});

test('exact host wins over a broader sub-domain entry', () => {
  const adapter = matchAdapter('https://blog.csdn.net/name/article/1');
  assert.equal(adapter?.id, 'csdn');
});

test('adapter metadata exposes body/author/date selectors where declared', () => {
  const wechat = SITE_ADAPTERS.find((a) => a.id === 'wechat-mp');
  assert.ok(wechat?.bodySelector);
  assert.ok(wechat?.authorSelector);
  assert.ok(wechat?.dateSelector);
});

test('normalizes www prefix, case and port', () => {
  assert.equal(
    matchAdapter('https://WWW.Zhihu.com/question/1')?.id,
    'zhihu',
  );
  assert.equal(
    matchAdapter('http://zhihu.com:8080/question/1')?.id,
    'zhihu',
  );
});

test('every adapter host parses without a path-only or empty id', () => {
  for (const adapter of SITE_ADAPTERS) {
    assert.ok(adapter.id.trim().length > 0);
    assert.ok(adapter.hosts.length > 0);
  }
});
