import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:pickclip/data/models/attachment.dart';
import 'package:pickclip/data/sync/attachment_paths.dart';
import 'package:pickclip/services/attachments/attachment_opener.dart';

void main() {
  late Directory tempDir;
  late List<Uri> launched;
  late bool launchResult;
  late Map<String, Uri?> remoteUrls;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('pickclip-attachment');
    launched = [];
    launchResult = true;
    remoteUrls = {};
  });

  tearDown(() async {
    if (await tempDir.exists()) {
      await tempDir.delete(recursive: true);
    }
  });

  Attachment attachment({
    String id = 'a1',
    String name = 'note.md',
    String? storagePath,
  }) {
    return Attachment(
      id: id,
      userId: 'user-1',
      itemId: 'item-1',
      kind: 'file',
      storagePath:
          storagePath ?? AttachmentPaths.localFileUri('${tempDir.path}/$name'),
      fileName: name,
      mimeType: 'text/markdown',
      sizeBytes: 12,
    );
  }

  AttachmentOpener buildOpener({
    Future<bool> Function(String path)? fileExists,
  }) {
    return AttachmentOpener(
      fileExists: fileExists ?? (path) => File(path).exists(),
      launch: (uri) async {
        launched.add(uri);
        return launchResult;
      },
      resolveRemoteUrl: (a) async => remoteUrls[a.storagePath],
    );
  }

  test('opens an existing local file with its file URI', () async {
    final file = File('${tempDir.path}/note.md')..writeAsStringSync('hello');
    final opener = buildOpener();

    final result = await opener.open(attachment());

    expect(result.status, AttachmentOpenStatus.opened);
    expect(result.uri, Uri.file(file.path));
    expect(launched, [Uri.file(file.path)]);
  });

  test('does not launch when the local file is missing', () async {
    final opener = buildOpener();

    final result = await opener.open(attachment());

    expect(result.status, AttachmentOpenStatus.missingLocalFile);
    expect(launched, isEmpty);
  });

  test(
    'reports launch failure when the platform cannot open the file',
    () async {
      File('${tempDir.path}/note.md').writeAsStringSync('hello');
      launchResult = false;
      final opener = buildOpener();

      final result = await opener.open(attachment());

      expect(result.status, AttachmentOpenStatus.launchFailed);
      expect(launched, hasLength(1));
    },
  );

  test('opens a signed remote URL for an uploaded attachment', () async {
    const remotePath = 'user-1/item-1/a1-note.md';
    final signed = Uri.parse('https://example.com/signed?token=secret');
    remoteUrls[remotePath] = signed;
    final opener = buildOpener();

    final result = await opener.open(
      attachment(storagePath: remotePath, name: 'note.md'),
    );

    expect(result.status, AttachmentOpenStatus.opened);
    expect(launched, [signed]);
  });

  test('reports unavailable remote URL when signing fails', () async {
    const remotePath = 'user-1/item-1/a1-note.md';
    final opener = buildOpener();

    final result = await opener.open(
      attachment(storagePath: remotePath, name: 'note.md'),
    );

    expect(result.status, AttachmentOpenStatus.remoteUrlUnavailable);
    expect(launched, isEmpty);
  });

  test(
    'does not treat metadata-only placeholder rows as openable files',
    () async {
      final opener = buildOpener();

      final result = await opener.open(
        attachment(storagePath: AttachmentPaths.localPath('a1')),
      );

      expect(result.status, AttachmentOpenStatus.unsupported);
      expect(launched, isEmpty);
    },
  );
}
