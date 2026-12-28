import 'package:flutter_test/flutter_test.dart';
import 'package:pickclip/services/link_preview/site_adapters.dart';

void main() {
  test('matches registered platforms by host', () {
    const cases = <List<String>>[
      ['https://mp.weixin.qq.com/s/abc123', 'wechat-mp'],
      ['https://blog.csdn.net/name/article/details/123', 'csdn'],
      ['https://blog.51cto.com/user/12345', '51cto'],
      ['https://www.zhihu.com/question/123/answer/456', 'zhihu'],
      ['https://www.xiaohongshu.com/explore/abc', 'xiaohongshu'],
      ['https://x.com/user/status/123', 'twitter-x'],
      ['https://mobile.twitter.com/user/status/123', 'twitter-x'],
      ['https://weibo.com/12345/post', 'weibo'],
      ['https://www.bilibili.com/read/c123', 'bilibili'],
      ['https://www.youtube.com/watch?v=abc', 'youtube'],
      ['https://youtu.be/abc', 'youtube'],
    ];
    for (final row in cases) {
      final adapter = matchSiteAdapter(row[0]);
      expect(adapter?.id, row[1], reason: row[0]);
    }
  });

  test('unmatched host returns null so generic heuristics apply', () {
    expect(matchSiteAdapter('https://example.com/article'), isNull);
    expect(matchSiteAdapter('https://unknown.example.org/post/1'), isNull);
  });

  test('normalizes www prefix, case and port', () {
    expect(matchSiteAdapter('https://WWW.Zhihu.com/question/1')?.id, 'zhihu');
    expect(matchSiteAdapter('http://zhihu.com:8080/question/1')?.id, 'zhihu');
  });

  test('every adapter declares id and at least one host', () {
    for (final adapter in siteAdapters) {
      expect(adapter.id.trim(), isNotEmpty);
      expect(adapter.hosts, isNotEmpty);
    }
  });
}
