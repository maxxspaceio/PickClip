import 'package:flutter_test/flutter_test.dart';
import 'package:pickclip/services/reader/reader_progress_store.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  late SharedPreferences preferences;
  late SharedPreferencesReaderProgressStore store;

  setUp(() async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    preferences = await SharedPreferences.getInstance();
    store = SharedPreferencesReaderProgressStore(preferences: preferences);
  });

  test('round-trips a valid fraction and content hash', () async {
    await store.save('item-1', 0.42, contentHash: 'hash-1');

    final progress = await store.load('item-1', contentHash: 'hash-1');
    expect(progress, isNotNull);
    expect(progress!.fraction, closeTo(0.42, 1e-9));
    expect(progress.contentHash, 'hash-1');
  });

  test('discards progress when the content hash changed', () async {
    await store.save('item-1', 0.42, contentHash: 'hash-1');

    expect(await store.load('item-1', contentHash: 'hash-2'), isNull);
  });

  test('keeps legacy progress without a saved hash', () async {
    await preferences.setString(
      'reader_progress:item-1',
      '{"fraction":0.31}',
    );

    final progress = await store.load('item-1', contentHash: 'new-hash');
    expect(progress?.fraction, closeTo(0.31, 1e-9));
  });

  test('removes stored position when scrolled back to top', () async {
    await store.save('item-1', 0.5);
    await store.save('item-1', 0);

    expect(await store.load('item-1'), isNull);
  });

  test('ignores invalid and out-of-range persisted values', () async {
    for (final raw in <String>[
      '',
      'not-json',
      '{"fraction":null}',
      '{"fraction":NaN}',
      '{"fraction":-0.1}',
      '{"fraction":1.1}',
    ]) {
      await preferences.setString('reader_progress:bad', raw);
      expect(await store.load('bad'), isNull);
    }
  });

  test('clear removes only the requested item', () async {
    await store.save('item-1', 0.2);
    await store.save('item-2', 0.8);

    await store.clear('item-1');

    expect(await store.load('item-1'), isNull);
    expect((await store.load('item-2'))?.fraction, closeTo(0.8, 1e-9));
  });
}
