import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:pickclip/services/import_export/bookmark_importer.dart';

void main() {
  final importer = BookmarkImporter();

  group('Raindrop JSON export', () {
    test('maps collection, tags, excerpt and saved date', () {
      final raincloud = jsonEncode({
        'items': [
          {
            'link': 'https://example.com/a',
            'title': '文章 A',
            'excerpt': '一段笔记摘要',
            'tags': ['AI', '工具'],
            'created': '2026-12-01T08:30:00Z',
            'collection': {'title': '阅读清单'},
          },
          {
            'link': 'https://example.com/b',
            'title': '文章 B',
            'tags': ['单发'],
          },
        ],
      });

      final items = importer.parse(raincloud, fileName: 'raindrop.json');
      expect(items.length, 2);

      final first = items[0];
      expect(first.url, 'https://example.com/a');
      expect(first.title, '文章 A');
      expect(first.excerpt, '一段笔记摘要');
      expect(first.tagIds, ['AI', '工具']);
      expect(first.collectionIds, ['阅读清单']);
      expect(first.siteName, 'example.com');
      expect(first.clippedAt.toIso8601String(), '2026-12-01T08:30:00.000Z');
      expect(first.metadata['imported'], true);
      expect(first.metadata['sourceFields'], {
        'link': 'url',
        'title': 'title',
        'excerpt': 'excerpt',
        'tags': 'tag',
        'created': 'savedAt',
        'collection.title': 'collection',
      });

      final second = items[1];
      expect(second.collectionIds, isEmpty);
      expect(second.tagIds, ['单发']);
    });

    test('maps author string and creator name to item author', () {
      final payload = jsonEncode({
        'items': [
          {'link': 'https://example.com/a', 'author': '张三'},
          {'link': 'https://example.com/b', 'creator': {'name': '李四'}},
        ],
      });
      final items = importer.parse(payload, fileName: 'raindrop.json');
      expect(items.length, 2);
      expect(items[0].author, '张三');
      expect(items[1].author, '李四');
    });

    test('maps article publication date separately from save date and records format', () {
      final payload = jsonEncode({
        'items': [
          {
            'link': 'https://example.com/a',
            'title': '文章 A',
            'created': '2026-12-01T08:30:00Z',
            'datePublished': '2026-11-15T12:00:00Z',
          },
          {
            'link': 'https://example.com/b',
            'title': '文章 B',
            'created': '2026-12-02T08:30:00Z',
          },
        ],
      });
      final items = importer.parse(payload, fileName: 'raindrop.json');
      expect(items.length, 2);

      final first = items[0];
      // Save time stays on clippedAt/createdAt; publication date lands on
      // publishedAt instead of being merged into the save timestamp.
      expect(first.clippedAt.toIso8601String(), '2026-12-01T08:30:00.000Z');
      expect(first.publishedAt!.toIso8601String(), '2026-11-15T12:00:00.000Z');
      expect(first.metadata['sourceFormat'], 'raindrop-json');

      final second = items[1];
      expect(second.publishedAt, isNull);
    });

    test('skips non-http links and malformed rows', () {      final payload = jsonEncode([
        {'link': 'https://example.com/ok', 'title': 'OK'},
        {'link': 'javascript:alert(1)'},
        {'title': 'no link'},
        'not an object',
      ]);
      final items = importer.parse(payload, fileName: 'raindrop.json');
      expect(items.single.url, 'https://example.com/ok');
    });
  });

  group('Pinboard JSON export', () {
    test('parses URL-keyed map with description, extended note, tags, time', () {
      final pinboard = jsonEncode({
        'https://example.com/pin': {
          'description': '书签标题',
          'extended': '长备注',
          'tags': 'research, flutter',
          'time': '2026-11-20T10:00:00Z',
        },
      });
      final items = importer.parse(pinboard, fileName: 'pinboard.json');
      final item = items.single;
      expect(item.url, 'https://example.com/pin');
      expect(item.title, '书签标题');
      expect(item.excerpt, '长备注');
      expect(item.tagIds, ['research', 'flutter']);
      expect(item.clippedAt.toIso8601String(), '2026-11-20T10:00:00.000Z');
      expect(item.metadata['sourceFormat'], 'pinboard-json');
      expect(item.metadata['sourceFields'], {
        'description': 'title',
        'extended': 'excerpt',
        'tags': 'tag',
        'time': 'savedAt',
      });
      expect(item.publishedAt, isNull);
    });
  });

  group('Instapaper CSV export', () {
    test('maps title, URL, selection note, folder and timestamp', () {
      const csv = 'Title,URL,Selection,Folder,Timestamp\n'
          '文章 X,https://example.com/x,选中的句子,稍后读,2026-10-05T09:00:00Z\n'
          '文章 Y,https://example.com/y,,,2026-10-06T09:00:00Z';
      final items = importer.parse(csv, fileName: 'instapaper.csv');
      expect(items.length, 2);
      final first = items[0];
      expect(first.title, '文章 X');
      expect(first.url, 'https://example.com/x');
      expect(first.excerpt, '选中的句子');
      expect(first.collectionIds, ['稍后读']);
      expect(first.clippedAt.toIso8601String(), '2026-10-05T09:00:00.000Z');
      expect(items[1].collectionIds, isEmpty);
      expect(items[1].excerpt, isNull);
      expect(first.metadata['sourceFields'], {
        'Title': 'title',
        'URL': 'url',
        'Selection': 'excerpt',
        'Folder': 'collection',
        'Timestamp': 'savedAt',
      });
    });
  });

  group('Netscape bookmark HTML', () {
    test('folder maps to collection, TAGS to tags, NOTE to excerpt', () {
      const html = '''
      <DL><DT><H3>技术收藏</H3>
      <DL><DT><A HREF="https://example.com/doc" ADD_DATE="1733049000" TAGS="dart, db">文档标题</A>
      <DD>这是条目备注。
      <DT><A HREF="https://example.com/second">第二篇</A>
      </DL></DL>''';
      final items = importer.parse(html, fileName: 'bookmarks.html');
      expect(items.length, 2);

      final first = items[0];
      expect(first.url, 'https://example.com/doc');
      expect(first.title, '文档标题');
      expect(first.collectionIds, ['技术收藏']);
      expect(first.tagIds, ['dart', 'db']);
      expect(first.excerpt, '这是条目备注。');
      expect(first.metadata['sourceFields'], {
        'href': 'url',
        'A:text': 'title',
        'TAGS': 'tag',
        'ADD_DATE': 'savedAt',
        'H3': 'collection',
        'DD': 'excerpt',
      });
      // ADD_DATE is a Unix second timestamp (1733049000 ≈ 2024-12-01).
      expect(first.clippedAt.year, 2024);

      expect(items[1].collectionIds, ['技术收藏']);
      expect(items[1].metadata['sourceFields'], {
        'href': 'url',
        'A:text': 'title',
        'H3': 'collection',
      });
      expect(items[1].tagIds, isEmpty);
    });

    test('decodes HTML entities in titles', () {
      const html = '<A HREF="https://example.com/e">A &amp; B &lt;code&gt;</A>';
      final item = importer.parse(html, fileName: 'bookmarks.html').single;
      expect(item.title, 'A & B <code>');
    });
  });

  group('generic fallback formats', () {
    test('URL list parses url and optional title', () {
      const text = 'https://example.com/one,第一条\nhttps://example.com/two';
      final items = importer.parse(text, fileName: 'links.txt');
      expect(items.length, 2);
      expect(items[0].title, '第一条');
      // A record without a title falls back to its canonical URL on the row.
      expect(items[1].title, 'https://example.com/two');
    });

    test('Markdown links parse title and URL from plain markdown exports', () {
      const markdown = '''
      - [文章 A](https://example.com/a)
      [文章 B](https://example.com/b)
      ''';
      final items = importer.parse(markdown, fileName: 'bookmarks.md');
      expect(items.map((e) => e.url).toList(), [
        'https://example.com/a',
        'https://example.com/b',
      ]);
      expect(items.map((e) => e.title).toList(), ['文章 A', '文章 B']);
    });

    test('generic CSV with Chinese header columns', () {
      const csv = '网址,标题,备注\nhttps://example.com/c,中文标题,一条备注';
      final items = importer.parse(csv, fileName: 'data.csv');
      final item = items.single;
      expect(item.url, 'https://example.com/c');
      expect(item.title, '中文标题');
      expect(item.excerpt, '一条备注');
      expect(item.metadata['sourceFields'], {
        '网址': 'url',
        '标题': 'title',
        '备注': 'excerpt',
      });
    });

    test('maps author column from English and Chinese headers', () {
      final english = importer.parse(
        'url,title,author\nhttps://example.com/a,文章 A,张三',
        fileName: 'data.csv',
      );
      expect(english.single.author, '张三');

      final chinese = importer.parse(
        '网址,标题,作者\nhttps://example.com/b,文章 B,李四',
        fileName: 'data.csv',
      );
      expect(chinese.single.author, '李四');
    });

    test('decodes 10-digit epoch seconds and 13-digit epoch milliseconds', () {
      final seconds = importer.parse(
        'url,title,time\nhttps://example.com/a,文章 A,1733049000',
        fileName: 'data.csv',
      );
      expect(seconds.single.clippedAt.year, 2024);

      final millis = importer.parse(
        'url,title,time\nhttps://example.com/b,文章 B,1733049000000',
        fileName: 'data.csv',
      );
      expect(millis.single.clippedAt.year, 2024);
      expect(millis.single.clippedAt.millisecondsSinceEpoch, 1733049000000);
    });

    test('separates published column from saved timestamp in CSV', () {
      final csv = 'url,title,time,published\n'
          'https://example.com/a,文章 A,2026-12-01T08:30:00Z,2026-11-15T12:00:00Z';
      final item = importer.parse(csv, fileName: 'data.csv').single;
      expect(item.clippedAt.toIso8601String(), '2026-12-01T08:30:00.000Z');
      expect(item.publishedAt!.toIso8601String(), '2026-11-15T12:00:00.000Z');
      expect(item.metadata['sourceFormat'], 'csv');
    });

    test('keeps explicit source name and falls back to the URL host', () {
      final explicit = importer.parse(
        'url,title,site\nhttps://example.com/a,文章 A,知乎专栏',
        fileName: 'data.csv',
      );
      expect(explicit.single.siteName, '知乎专栏');

      final fallback = importer.parse(
        'url,title\nhttps://www.example.com/b,文章 B',
        fileName: 'data.csv',
      );
      expect(fallback.single.siteName, 'example.com');
    });
  });

  test('canonical URL strips tracking parameters for de-duplication', () {
    const html = '<A HREF="https://example.com/x?utm_source=wechat">标题</A>';
    final item = importer.parse(html, fileName: 'bookmarks.html').single;
    expect(item.canonicalUrl, 'https://example.com/x');
  });

  test('empty input returns no records', () {
    expect(importer.parse('   ', fileName: 'x.json'), isEmpty);
  });
}
