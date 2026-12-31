import 'package:flutter_test/flutter_test.dart';
import 'package:pickclip/features/settings/sync_channels.dart';

void main() {
  group('SyncChannel model', () {
    test('channel ids are unique', () {
      final ids = SyncChannel.channels.map((c) => c.id).toList();
      expect(ids.toSet().length, ids.length);
    });

    test('only local and Supabase are available; blockers are null there', () {
      expect(SyncChannel.available.map((c) => c.id), ['local', 'supabase']);
      for (final c in SyncChannel.available) {
        expect(c.blocker, isNull);
        expect(c.isAvailable, isTrue);
      }
    });

    test('blocked channels carry a non-empty blocker note', () {
      expect(SyncChannel.blocked.map((c) => c.id), ['webdav', 's3', 'lan']);
      for (final c in SyncChannel.blocked) {
        expect(c.isAvailable, isFalse);
        expect(c.blocker, isNotNull);
        expect(c.blocker!.trim(), isNotEmpty);
      }
    });

    test('blocked channel blockers name the missing dependency, not a fake client', () {
      final byId = {for (final c in SyncChannel.blocked) c.id: c.blocker!};
      expect(byId['webdav'], contains('WebDAV'));
      expect(byId['s3'], contains('S3 / R2'));
      expect(byId['lan'], contains('LAN'));
      for (final note in byId.values) {
        expect(note, contains('不'));
      }
    });
  });

  group('ExternalImporter model', () {
    test('ids are unique', () {
      final ids = ExternalImporter.importers.map((i) => i.id).toList();
      expect(ids.toSet().length, ids.length);
    });

    test('local-file exporters are available; service-backed ones blocked', () {
      expect(ExternalImporter.available.map((i) => i.id), [
        'chrome-bookmarks',
        'raindrop',
        'instapaper',
        'pinboard',
        'obsidian',
      ]);
      expect(ExternalImporter.blocked.map((i) => i.id), [
        'twitter-favorites',
        'bilibili-favorites',
        'notion',
        'readwise',
        'pocket',
      ]);

      final markdown = ExternalImporter.importers.firstWhere(
        (i) => i.id == 'obsidian',
      );
      expect(markdown.label, contains('Markdown'));
      expect(markdown.description, contains('front matter'));
      expect(markdown.blocker, isNull);
    });

    test('blocked importers carry a non-empty blocker note', () {
      for (final i in ExternalImporter.blocked) {
        expect(i.isAvailable, isFalse);
        expect(i.blocker, isNotNull);
        expect(i.blocker!.trim(), isNotEmpty);
      }
    });
  });
}
