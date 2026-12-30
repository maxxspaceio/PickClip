import 'package:flutter_test/flutter_test.dart';
import 'package:pickclip/services/library/library_view_preferences.dart';
import 'package:pickclip/state/clip_store.dart';

class _MemoryViewPreferences implements LibraryViewPreferences {
  LibraryViewState? saved;
  int saveCount = 0;
  int clearCount = 0;

  @override
  Future<LibraryViewState?> load() async => saved;

  @override
  Future<void> save(LibraryViewState state) async {
    saved = state;
    saveCount++;
  }

  @override
  Future<void> clear() async {
    saved = null;
    clearCount++;
  }
}

void main() {
  late _MemoryViewPreferences preferences;
  late ClipStore store;

  setUp(() {
    preferences = _MemoryViewPreferences();
    store = ClipStore(viewPreferences: preferences);
  });

  tearDown(() => store.dispose());

  test('hydrates sort and filters without writing back', () async {
    preferences.saved = const LibraryViewState(
      sortOrder: 'title',
      tag: 'AI',
      collection: '阅读',
      category: 'AI/架构',
      source: 'Example',
      status: 'failed',
    );

    await store.hydrateViewPreferences();

    expect(store.sortOrder, SortOrder.title);
    expect(store.activeTag, 'AI');
    expect(store.activeCollection, '阅读');
    expect(store.activeCategory, 'AI/架构');
    expect(store.activeSource, 'Example');
    expect(store.activeStatusFilter, ItemStatusFilter.failed);
    expect(preferences.saveCount, 0);
  });

  test('ignores unknown enum values during hydration', () async {
    preferences.saved = const LibraryViewState(
      sortOrder: 'future',
      status: 'future-status',
    );

    await store.hydrateViewPreferences();

    expect(store.sortOrder, SortOrder.newest);
    expect(store.activeStatusFilter, isNull);
  });

  test('persists sort cycles and filter changes', () async {
    await store.hydrateViewPreferences();

    store.cycleSortOrder();
    expect(store.sortOrder, SortOrder.oldest);
    expect(preferences.saved?.sortOrder, 'oldest');

    store.setTagFilter(' AI ');
    expect(store.activeTag, 'AI');
    expect(preferences.saved?.tag, 'AI');

    store.setCollectionFilter('阅读');
    expect(preferences.saved?.collection, '阅读');

    store.setStatusFilter(ItemStatusFilter.ready);
    expect(preferences.saved?.status, 'ready');
  });

  test('does not persist unchanged filters and persists clearing', () {
    store.setTagFilter(null);
    expect(preferences.saveCount, 0);

    store.setTagFilter('AI');
    expect(preferences.saveCount, 1);

    store.clearFilters();
    expect(store.activeTag, isNull);
    expect(preferences.saved?.tag, isNull);
    expect(preferences.saved?.hasFilters, isFalse);
  });
}
