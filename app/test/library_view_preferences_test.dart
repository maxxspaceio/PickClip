import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:pickclip/services/library/library_view_preferences.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  late SharedPreferences preferences;
  late SharedPreferencesLibraryViewPreferences store;

  setUp(() async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    preferences = await SharedPreferences.getInstance();
    store = SharedPreferencesLibraryViewPreferences(preferences: preferences);
  });

  test('round-trips sort order and normalized filters', () async {
    const state = LibraryViewState(
      sortOrder: 'title',
      tag: ' AI ',
      collection: '阅读',
      category: 'AI/架构',
      source: 'Example',
      status: 'failed',
    );

    await store.save(state);
    final restored = await store.load();

    expect(restored, isNotNull);
    expect(restored!.sortOrder, 'title');
    expect(restored.tag, 'AI');
    expect(restored.collection, '阅读');
    expect(restored.category, 'AI/架构');
    expect(restored.source, 'Example');
    expect(restored.status, 'failed');
  });

  test('treats blank filters as null and falls back for unknown enums',
      () async {
    await preferences.setString(
      'library_view_state:v1',
      jsonEncode(<String, dynamic>{
        'sortOrder': 'future-order',
        'tag': '   ',
        'collection': '',
        'status': 'future-status',
      }),
    );

    final state = await store.load();

    expect(state, isNotNull);
    expect(state!.sortOrder, 'newest');
    expect(state.tag, isNull);
    expect(state.collection, isNull);
    expect(state.status, isNull);
  });

  test('returns null for missing, non-object and malformed payloads',
      () async {
    expect(await store.load(), isNull);

    await preferences.setString('library_view_state:v1', '[]');
    expect(await store.load(), isNull);

    await preferences.setString('library_view_state:v1', '{not json');
    expect(await store.load(), isNull);
  });

  test('clear removes the persisted row', () async {
    await store.save(const LibraryViewState(sortOrder: 'oldest'));
    expect(await store.load(), isNotNull);

    await store.clear();
    expect(await store.load(), isNull);
  });
}
