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

  group('Markdown / Obsidian notes', () {
    test('parses front matter, body, tags, collections and dates', () {
      const markdown = '''---
title: 笔记标题
url: https://example.com/note?utm_source=test
tags: [AI, 工具]
collections:
  - 阅读
  - 工作
author: Maxx
published: 2026-12-01
created: 2026-11-30T08:30:00Z
---

# 笔记标题

这是笔记正文，包含 [原文链接](https://example.com/body)。
''';

      final items = importer.parse(
        markdown,
        fileName: 'note.markdown',
        sourcePath: '/vault/工作/note.markdown',
      );

      expect(items, hasLength(1));
      final item = items.single;
      expect(item.canonicalUrl, 'https://example.com/note');
      expect(item.url, 'https://example.com/note?utm_source=test');
      expect(item.title, '笔记标题');
      expect(item.author, 'Maxx');
      expect(item.tagIds, ['AI', '工具']);
      expect(item.collectionIds, ['阅读', '工作']);
      expect(item.publishedAt?.year, 2026);
      expect(item.publishedAt?.month, 12);
      expect(item.publishedAt?.day, 1);
      expect(item.clippedAt.toUtc(), DateTime.utc(2026, 11, 30, 8, 30));
      expect(item.content, contains('这是笔记正文'));
      expect(item.content, contains('https://example.com/body'));
      expect(item.excerpt, '这是笔记正文，包含 原文链接。');
      expect(item.metadata['sourceFormat'], 'markdown-note');
      expect(item.metadata['sourcePath'], '/vault/工作/note.markdown');
      expect(item.metadata['sourceFields'], {
        'title': 'title',
        'url': 'url',
        'tags': 'tag',
        'collections': 'collection',
        'author': 'author',
        'published': 'publishedAt',
        'created': 'savedAt',
      });
    });

    test('extracts Obsidian wikilink targets, headings and aliases', () {
      const markdown = '''# 笔记标题

参见 [[Other Note]]、[[Other Note#章节|显示别名]] 和
[[assets/design.md|设计稿]]，重复的 [[Other Note]] 只保留一次。
''';

      final item = importer.parse(
        markdown,
        fileName: 'note.md',
        sourcePath: '/vault/工作/note.md',
      ).single;

      expect(item.metadata['wikilinks'], [
        {'target': 'Other Note'},
        {
          'target': 'Other Note',
          'heading': '章节',
          'alias': '显示别名',
        },
        {'target': 'assets/design', 'alias': '设计稿'},
      ]);
      expect(item.content, contains('[[Other Note]]'));
      expect(item.excerpt, contains('Other Note'));
      expect(item.excerpt, contains('显示别名'));
    });

    test('ignores wikilink-like text inside Markdown code spans and blocks', () {
      const markdown = '''# 代码笔记

行内示例 `[[Not A Link]]`。

```markdown
[[Also Not A Link]]
```

真实链接：[[Real Note]]。
''';

      final item = importer.parse(markdown, fileName: 'code.md').single;

      expect(item.metadata['wikilinks'], [
        {'target': 'Real Note'},
      ]);
    });

    test('resolves heading-only wikilinks to the current note name', () {
      const markdown = '# 当前笔记\n\n见 [[#本章节]]。';

      final item = importer.parse(
        markdown,
        fileName: 'current.md',
        sourcePath: '/vault/current.md',
      ).single;

      expect(item.metadata['wikilinks'], [
        {'target': 'current', 'heading': '本章节'},
      ]);
    });

    test('extracts local Markdown images and files with resolved paths', () {
      const markdown = '''# 笔记

![hero](assets/hero.png "Hero title")
![photo](./images/photo.jpg)
![parent](../attachments/old.webp)
![[assets/diagram.pdf|设计图]]
[说明文档](./docs/guide.md)
[远程图片](https://example.com/a.png)
`![code](assets/code.png)`
''';

      final item = importer.parse(
        markdown,
        fileName: 'note.md',
        sourcePath: '/vault/工作/note.md',
      ).single;

      expect(item.metadata['attachmentReferences'], [
        {
          'src': 'assets/hero.png',
          'kind': 'image',
          'alt': 'hero',
          'resolvedPath': '/vault/工作/assets/hero.png',
          'mimeType': 'image/png',
        },
        {
          'src': './images/photo.jpg',
          'kind': 'image',
          'alt': 'photo',
          'resolvedPath': '/vault/工作/images/photo.jpg',
          'mimeType': 'image/jpeg',
        },
        {
          'src': '../attachments/old.webp',
          'kind': 'image',
          'alt': 'parent',
          'resolvedPath': '/vault/attachments/old.webp',
          'mimeType': 'image/webp',
        },
        {
          'src': 'assets/diagram.pdf',
          'kind': 'file',
          'alt': '设计图',
          'resolvedPath': '/vault/工作/assets/diagram.pdf',
          'mimeType': 'application/pdf',
        },
        {
          'src': './docs/guide.md',
          'kind': 'file',
          'alt': '说明文档',
          'resolvedPath': '/vault/工作/docs/guide.md',
          'mimeType': 'text/markdown',
        },
      ]);
      expect(item.metadata['wikilinks'], isNull);
    });

    test('deduplicates attachment references by resolved path and ignores code',
        () {
      const markdown = '''![hero](assets/hero.png)
![hero again](./assets/hero.png)
```markdown
![code](assets/code.png)
```
''';

      final item = importer.parse(
        markdown,
        fileName: 'note.md',
        sourcePath: '/vault/note.md',
      ).single;

      expect(item.metadata['attachmentReferences'], hasLength(1));
      expect(
        (item.metadata['attachmentReferences'] as List).single['resolvedPath'],
        '/vault/assets/hero.png',
      );
    });

    test('uses first body markdown link when front matter has no URL', () {
      const markdown = '''# 无 front matter

参考 [项目主页](https://example.com/body-source)。
''';

      final item = importer.parse(markdown, fileName: 'note.md').single;

      expect(item.url, 'https://example.com/body-source');
      expect(item.canonicalUrl, 'https://example.com/body-source');
      expect(item.title, '无 front matter');
      expect(item.content, contains('https://example.com/body-source'));
    });

    test('uses deterministic local file locator for notes without a link', () {
      const markdown = '# 本地笔记\n\n只有正文，没有链接。';

      final first = importer.parse(
        markdown,
        fileName: 'local.md',
        sourcePath: '/vault/local.md',
      ).single;
      final second = importer.parse(
        markdown,
        fileName: 'local.md',
        sourcePath: '/vault/local.md',
      ).single;

      expect(first.url, 'file:///vault/local.md');
      expect(first.canonicalUrl, startsWith('local://markdown/'));
      expect(first.siteName, '本地 Markdown');
      expect(first.content, contains('只有正文'));
      expect(second.url, 'file:///vault/local.md');
      expect(second.canonicalUrl, first.canonicalUrl);

      final moved = importer.parse(
        markdown,
        fileName: 'local.md',
        sourcePath: '/other-vault/local.md',
      ).single;
      expect(moved.url, 'file:///other-vault/local.md');
      expect(moved.canonicalUrl, first.canonicalUrl);
    });
  });

  test('empty input returns no records', () {
    expect(importer.parse('   ', fileName: 'x.json'), isEmpty);
  });
}
