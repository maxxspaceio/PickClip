import 'package:flutter_test/flutter_test.dart';
import 'package:pickclip/data/models/clip_item.dart';
import 'package:pickclip/features/detail/wikilink_reader.dart';

ClipItem _note(
  String id,
  String path,
  String title, {
  Map<String, dynamic> metadata = const {},
}) {
  final now = DateTime.utc(2026, 12, 31);
  return ClipItem(
    id: id,
    userId: 'user-1',
    canonicalUrl: 'https://example.com/$id',
    url: 'https://example.com/$id',
    title: title,
    clippedAt: now,
    createdAt: now,
    updatedAt: now,
    metadata: {
      'sourceFormat': 'markdown-note',
      'sourcePath': path,
      ...metadata,
    },
  );
}

void main() {
  group('WikilinkBodyParser', () {
    test('parses visible alias links with offsets', () {
      final matches = WikilinkBodyParser.parse('前文 [[目标笔记|跳转目标]] 后文');

      expect(matches, hasLength(1));
      final link = matches.single;
      expect(link.target, '目标笔记');
      expect(link.alias, '跳转目标');
      expect(link.raw, '[[目标笔记|跳转目标]]');
      expect(
        '前文 [[目标笔记|跳转目标]] 后文'.substring(link.start, link.end),
        link.raw,
      );
    });

    test('ignores code spans, code blocks and embeds', () {
      final content = '''
`[[inline-code]]`

```
[[block-code]]
```

![[asset.png]]
[[visible]]
''';
      final matches = WikilinkBodyParser.parse(content);

      expect(matches, hasLength(1));
      expect(matches.single.target, 'visible');
    });
  });

  group('WikilinkReaderModel', () {
    test('resolves body occurrences from imported metadata', () {
      final source = _note('source', 'notes/source.md', '来源', metadata: {
        'wikilinks': [
          {'target': '目标笔记', 'alias': '跳转目标'},
        ],
      });
      final target = _note('target', 'notes/target.md', '目标笔记');

      final model = WikilinkReaderModel.fromItem(source, [source, target]);
      final occurrence = WikilinkBodyParser.parse('[[目标笔记|跳转目标]]').single;

      expect(model.links.single.isResolved, isTrue);
      expect(model.links.single.resolvedItemId, 'target');
      expect(model.forOccurrence(occurrence)?.resolvedItemId, 'target');
    });

    test('keeps ambiguous candidates and matches heading-specific links', () {
      final source = _note('source', 'notes/source.md', '来源', metadata: {
        'wikilinks': [
          {'target': '共享笔记', 'heading': '章节一'},
          {'target': '共享笔记', 'heading': '章节二'},
        ],
      });
      final first = _note('first', 'a/共享笔记.md', '共享笔记');
      final second = _note('second', 'b/共享笔记.md', '共享笔记');

      final model = WikilinkReaderModel.fromItem(source, [
        source,
        first,
        second,
      ]);

      expect(model.links.every((link) => link.isAmbiguous), isTrue);
      expect(model.links.first.candidateItemIds, ['first', 'second']);

      final headingOne = WikilinkBodyParser.parse('[[共享笔记#章节一]]').single;
      final headingTwo = WikilinkBodyParser.parse('[[共享笔记#章节二]]').single;
      expect(model.forOccurrence(headingOne)?.heading, '章节一');
      expect(model.forOccurrence(headingTwo)?.heading, '章节二');
    });
  });
}
