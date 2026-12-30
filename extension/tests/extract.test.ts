import { test } from 'node:test';
import assert from 'node:assert/strict';
import { scoreBlock, pickMainText, resolveMeta, estimateStats } from '../src/extract';

test('scoreBlock penalizes short and link-heavy blocks', () => {
  assert.equal(scoreBlock({ text: '短', tag: 'p' }), 0);
  const long = scoreBlock({ text: '这是一段足够长的正文内容，包含完整的句子和信息。'.repeat(5), tag: 'p' });
  assert.ok(long > 100);
  const nav = scoreBlock({ text: '链接1 https://a.com 链接2 https://b.com 链接3 https://c.com 链接4 https://d.com 链接5 https://e.com', tag: 'div' });
  assert.ok(nav < long);
});

test('pickMainText keeps high-score blocks in original order', () => {
  const blocks = [
    { text: '导航菜单 首页 关于 联系', tag: 'div' },
    { text: '这是第一段正文，内容足够长，应该被选中。'.repeat(4), tag: 'p' },
    { text: '这是第二段正文，同样足够长，也应该被选中。'.repeat(4), tag: 'p' },
  ];
  const out = pickMainText(blocks);
  assert.ok(out.includes('第一段正文'));
  assert.ok(out.includes('第二段正文'));
  assert.ok(!out.includes('导航菜单'));
  assert.ok(out.indexOf('第一段') < out.indexOf('第二段'));
});

test('pickMainText drops duplicate blocks with identical text', () => {
  const paragraph = '这是一段足够长的正文内容，重复出现两次也只应保留一次。'.repeat(4);
  const blocks = [
    { text: paragraph, tag: 'p' },
    { text: paragraph, tag: 'p' },
    { text: '这是另一段独立的正文，长度同样足够被选中。'.repeat(4), tag: 'p' },
  ];
  const out = pickMainText(blocks);
  const occurrences = out.split(paragraph).length - 1;
  assert.equal(occurrences, 1);
  assert.ok(out.includes('另一段独立的正文'));
});

test('resolveMeta prefers og tags', () => {
  const meta = resolveMeta({
    docTitle: '页面标题',
    ogTitle: 'OG 标题',
    ogSiteName: 'Example 站',
    ogAuthor: '张三',
    articlePublished: '2026-12-13T10:00:00Z',
    hostname: 'example.com',
  });
  assert.equal(meta.title, 'OG 标题');
  assert.equal(meta.siteName, 'Example 站');
  assert.equal(meta.author, '张三');
  assert.equal(meta.publishedAt, '2026-12-13T10:00:00Z');
});

test('estimateStats counts CJK chars and words', () => {
  const s = estimateStats('这是中文内容 hello world');
  assert.ok(s.wordCount >= 5);
  assert.ok(s.readingMinutes >= 1);
});

test('pickMainText prefers article paragraphs over navigation and headings', () => {
  // Mirrors the offline block shape collected by content.ts: nav divs,
  // headings and long article paragraphs compete; the body paragraphs win.
  const blocks = [
    // Short nav block: under the 20-char threshold so scoreBlock zeroes it.
    { text: '首页 归档 标签', tag: 'div' },
    { text: '章节标题：架构复盘', tag: 'h2' },
    {
      text: '第一段正文：三端共享同一套解析规则，扩展负责 DOM 打分挑选正文，桌面与移动端复用纯函数 HTML 解析器。'.repeat(3),
      tag: 'p',
    },
    {
      text: '第二段正文：离线队列保证弱网环境下先本地入库，联网后再同步摘要、向量标签与远端副本。'.repeat(3),
      tag: 'p',
    },
  ];
  const out = pickMainText(blocks);
  assert.ok(out.includes('第一段正文'));
  assert.ok(out.includes('第二段正文'));
  assert.ok(!out.includes('站点导航入口'));
  assert.ok(out.indexOf('第一段') < out.indexOf('第二段'));
});

test('scoreBlock downweights headings and link-heavy navigation blocks', () => {
  const heading = scoreBlock({ text: '章节标题内容足够长，用于验证标题块打分低于普通段落。', tag: 'h1' });
  const paragraph = scoreBlock({ text: '普通段落内容足够长，用于验证段落块打分高于标题块。'.repeat(3), tag: 'p' });
  assert.ok(paragraph > heading);

  const links = [
    '链接一 https://a.example.com',
    '链接二 https://b.example.com',
    '链接三 https://c.example.com',
    '链接四 https://d.example.com',
    '链接五 https://e.example.com',
  ].join(' ');
  const nav = scoreBlock({ text: links, tag: 'div' });
  assert.ok(nav < paragraph);
});

test('pickMainText returns empty string when every block is too short or duplicate nav', () => {
  const blocks = [
    { text: '短', tag: 'p' },
    { text: '导航', tag: 'div' },
  ];
  assert.equal(pickMainText(blocks), '');
});
