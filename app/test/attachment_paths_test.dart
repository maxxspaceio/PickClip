import 'package:flutter_test/flutter_test.dart';
import 'package:weaveclip/data/sync/attachment_paths.dart';

void main() {
  group('AttachmentPaths.buildStoragePath', () {
    test('builds user/item/id/name path matching RLS foldername policy', () {
      final path = AttachmentPaths.buildStoragePath(
        userId: 'user-1',
        itemId: 'item-1',
        attachmentId: 'att-1',
        fileName: '截图.png',
      );
      expect(path, 'user-1/item-1/att-1-截图.png');
    });

    test('sanitizes path separators and illegal characters', () {
      final path = AttachmentPaths.buildStoragePath(
        userId: 'u',
        itemId: 'i',
        attachmentId: 'a',
        fileName: '../../etc/passwd?x=1.png',
      );
      // Directory traversal segments are dropped; only structural slashes remain.
      expect(path.contains('..'), false);
      expect(path.contains('/'), true);
      // '?' and '=' are replaced with underscores; extension preserved.
      expect(path.endsWith('passwd_x_1.png'), true);
    });

    test('falls back to file when name is empty', () {
      final path = AttachmentPaths.buildStoragePath(
        userId: 'u',
        itemId: 'i',
        attachmentId: 'a',
        fileName: '   ',
      );
      expect(path, 'u/i/a-file');
    });
  });

  group('AttachmentPaths.mimeFromExtension', () {
    test('maps common extensions', () {
      expect(AttachmentPaths.mimeFromExtension('截图.png'), 'image/png');
      expect(AttachmentPaths.mimeFromExtension('a.jpg'), 'image/jpeg');
      expect(AttachmentPaths.mimeFromExtension('doc.pdf'), 'application/pdf');
      expect(AttachmentPaths.mimeFromExtension('note.md'), 'text/markdown');
    });

    test('returns null for unknown or missing extension', () {
      expect(AttachmentPaths.mimeFromExtension('noext'), null);
      expect(AttachmentPaths.mimeFromExtension('x.xyz'), null);
    });
  });

  group('AttachmentPaths.kindFromMime', () {
    test('image mime maps to image', () {
      expect(AttachmentPaths.kindFromMime('image/png'), 'image');
      expect(AttachmentPaths.kindFromMime('image/jpeg'), 'image');
    });

    test('video/audio maps to snapshot', () {
      expect(AttachmentPaths.kindFromMime('video/mp4'), 'snapshot');
      expect(AttachmentPaths.kindFromMime('audio/mpeg'), 'snapshot');
    });

    test('other and null map to file', () {
      expect(AttachmentPaths.kindFromMime('application/pdf'), 'file');
      expect(AttachmentPaths.kindFromMime(null), 'file');
      expect(AttachmentPaths.kindFromMime(''), 'file');
    });
  });

  group('AttachmentPaths.formatSize', () {
    test('formats bytes, KB, MB', () {
      expect(AttachmentPaths.formatSize(512), '512 B');
      expect(AttachmentPaths.formatSize(2048), '2.0 KB');
      expect(AttachmentPaths.formatSize(1024 * 1024 * 3), '3.0 MB');
    });

    test('empty for null or zero', () {
      expect(AttachmentPaths.formatSize(null), '');
      expect(AttachmentPaths.formatSize(0), '');
    });
  });
}
