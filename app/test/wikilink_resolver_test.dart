import 'package:flutter_test/flutter_test.dart';
import 'package:pickclip/data/models/clip_item.dart';
import 'package:pickclip/services/import_export/wikilink_resolver.dart';

void main() {
  final resolver = const WikilinkResolver();
  final now = DateTime.utc(2026, 12, 31);

  ClipItem note(
    String id,
    String path, {
    String? title,
    String? sourceFormat = 'markdown-note',
  }) {
    return ClipItem(
      id: id,
      userId: 'local-user',
      canonicalUrl: 'local://markdown/$id',
      url: 'file://$path',
      title: title ??
          path
              .split('/')
              .last
              .replaceAll('.markdown', '')
              .replaceAll('.md', ''),
      clippedAt: now,
      createdAt: now,
      updatedAt: now,
      metadata: {
        'sourceFormat': sourceFormat,
        'sourcePath': path,
      },
    );
  }

  ClipItem sourceWith(List<Map<String, dynamic>> links) {
    return ClipItem(
      id: 'source',
      userId: 'local-user',
      canonicalUrl: 'local://markdown/source',
      url: 'file:///vault/source.md',
      title: 'Source',
      clippedAt: now,
      createdAt: now,
      updatedAt: now,
      metadata: {
        'sourceFormat': 'markdown-note',
        'sourcePath': '/vault/source.md',
        'wikilinks': links,
      },
    );
  }

  test('resolves a vault-relative path and preserves link fields', () {
    final source = sourceWith([
      {'target': 'notes/Target', 'heading': 'Section', 'alias': '显示名'},
    ]);
    final target = note('target-id', '/vault/notes/Target.md');

    final result = resolver.resolveItem(source, [source, target]);

    expect(result.single, {
      'target': 'notes/Target',
      'heading': 'Section',
      'alias': '显示名',
      'resolutionStatus': 'resolved',
      'resolvedItemId': 'target-id',
      'resolvedSourcePath': '/vault/notes/Target.md',
    });
  });

  test('falls back to note title when file name differs', () {
    final source = sourceWith([
      {'target': 'Design Notes'},
    ]);
    final target = note(
      'title-id',
      '/vault/renamed-file.md',
      title: 'Design Notes',
    );

    final result = resolver.resolveItem(source, [source, target]);

    expect(result.single['resolutionStatus'], 'resolved');
    expect(result.single['resolvedItemId'], 'title-id');
  });

  test('marks multiple same-basename notes as ambiguous', () {
    final source = sourceWith([
      {'target': 'Common'},
    ]);
    final first = note('first', '/vault/a/Common.md');
    final second = note('second', '/vault/b/Common.markdown');

    final result = resolver.resolveItem(source, [source, first, second]);

    expect(result.single['resolutionStatus'], 'ambiguous');
    expect(result.single['candidateItemIds'], ['first', 'second']);
    expect(result.single.containsKey('resolvedItemId'), isFalse);
  });

  test('marks missing links unresolved and clears stale resolution fields', () {
    final source = sourceWith([
      {
        'target': 'Missing',
        'resolvedItemId': 'old-id',
        'resolvedSourcePath': '/old/path.md',
        'candidateItemIds': ['old-id'],
      },
    ]);

    final result = resolver.resolveItem(source, [source]);

    expect(result.single['resolutionStatus'], 'unresolved');
    expect(result.single.containsKey('resolvedItemId'), isFalse);
    expect(result.single.containsKey('resolvedSourcePath'), isFalse);
    expect(result.single.containsKey('candidateItemIds'), isFalse);
  });

  test('does not use non-markdown bookmarks as vault candidates', () {
    final source = sourceWith([
      {'target': 'Common'},
    ]);
    final bookmark = note(
      'bookmark',
      '/imports/common.html',
      title: 'Common',
      sourceFormat: 'netscape-html',
    );

    final result = resolver.resolveItem(source, [source, bookmark]);

    expect(result.single['resolutionStatus'], 'unresolved');
  });
}
