import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:pickclip/services/import_export/import_file_discovery.dart';

void main() {
  late Directory root;

  setUp(() {
    root = Directory.systemTemp.createTempSync('pickclip_folder_scan_');
  });

  tearDown(() {
    if (root.existsSync()) root.deleteSync(recursive: true);
  });

  String write(String relativePath, [String content = 'https://example.com/x']) {
    final file = File('${root.path}/$relativePath');
    file.parent.createSync(recursive: true);
    file.writeAsStringSync(content);
    return file.path;
  }

  group('ImportFileDiscovery', () {
    test('recursively lists supported files in sorted order', () {
      final b = write('sub/b.md');
      final a = write('a.csv');
      final nested = write('deep/nested/links.txt');
      write('image.png');

      final files = ImportFileDiscovery.listSupportedFiles(root.path);

      expect(files, [a, nested, b]);
    });

    test('skips hidden directories while retaining visible nested files', () {
      final visible = write('vault/note.md');
      write('.git/config.json');
      write('.obsidian/workspace.json');

      final files = ImportFileDiscovery.listSupportedFiles(root.path);

      expect(files, [visible]);
    });

    test('can scan only the selected directory level', () {
      final top = write('top.md');
      write('sub/nested.md');

      final files = ImportFileDiscovery.listSupportedFiles(
        root.path,
        recursive: false,
      );

      expect(files, [top]);
    });

    test('expands folders and preserves explicit missing or unsupported files',
        () {
      final note = write('vault/note.md');
      final unsupported = write('export.pdf');
      const missing = '/tmp/pickclip-does-not-exist.csv';

      final expanded = ImportFileDiscovery.expandPaths([
        root.path,
        unsupported,
        missing,
      ]);

      expect(expanded, containsAll([note, unsupported, missing]));
      expect(expanded.length, 3);
    });

    test('ignores blank paths and missing folders without throwing', () {
      expect(
        ImportFileDiscovery.expandPaths(['  ', '${root.path}/missing-folder']),
        ['${root.path}/missing-folder'],
      );
    });
  });
}
