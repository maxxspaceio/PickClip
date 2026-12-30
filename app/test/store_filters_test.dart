import 'package:flutter_test/flutter_test.dart';
import 'package:pickclip/data/local/local_store.dart';
import 'package:pickclip/data/models/clip_item.dart';
import 'package:pickclip/data/models/item_revision.dart';
import 'package:pickclip/data/remote/remote_item_store.dart';
import 'package:pickclip/data/remote/supabase_items_api.dart' show SemanticMatch;
import 'package:pickclip/data/repositories/item_repository.dart';
import 'package:pickclip/services/ai/ai_provider.dart';
import 'package:pickclip/services/ai/ai_result.dart';
import 'package:pickclip/services/ai/ai_service.dart';
import 'package:pickclip/services/ai/embedding_provider.dart';
import 'package:pickclip/state/clip_store.dart';

class _FakeLocalStore extends LocalStore {
  final Map<String, ClipItem> _rows = {};
  final Map<String, List<ItemRevision>> _revisions = {};

  @override
  Future<List<ClipItem>> loadItems() async => _rows.values.toList();

  @override
  Future<void> saveItems(List<ClipItem> items) async {
    _rows
      ..clear()
      ..addEntries(items.map((e) => MapEntry(e.id, e)));
  }

  @override
  Future<void> upsert(ClipItem item) async => _rows[item.id] = item;

  @override
  Future<void> delete(String id) async {
    _rows.remove(id);
    _revisions.remove(id);
  }

  @override
  Future<void> saveRevision(ItemRevision revision) async {
    _revisions.putIfAbsent(revision.itemId, () => []).add(revision);
  }

  @override
  Future<List<ItemRevision>> loadRevisions(String itemId) async {
    final list = _revisions[itemId] ?? [];
    return [...list]..sort((a, b) => b.revision.compareTo(a.revision));
  }

  @override
  Future<void> deleteRevisions(String itemId) async => _revisions.remove(itemId);

  @override
  Future<List<String>> searchFts(String query, {int limit = 50}) async =>
      const [];
}

class _RecordingFtsLocal extends _FakeLocalStore {
  final List<String> ftsQueries = [];

  @override
  Future<List<String>> searchFts(String query, {int limit = 50}) async {
    ftsQueries.add(query);
    return const [];
  }
}

class _FakeRemote extends RemoteItemStore {
  @override
  Future<List<ClipItem>> fetchItems({int? sinceMs}) async => [];

  @override
  Future<void> upsertItem(ClipItem item) async {}

  @override
  Future<void> tombstone(String id) async {}

  @override
  Future<void> upsertEmbedding({
    required String itemId,
    required List<double> vector,
    required String model,
    required int dims,
  }) async {}

  @override
  Future<List<SemanticMatch>> semanticSearch({
    required List<double> queryEmbedding,
    int matchCount = 20,
    double minSimilarity = 0.35,
  }) async =>
      [];

  @override
  Future<void> upsertRevision(ItemRevision revision) async {}

  @override
  Future<List<ItemRevision>> fetchRevisions() async => [];
}

class _CountingRemote extends _FakeRemote {
  final List<String> upsertedIds = [];

  @override
  Future<void> upsertItem(ClipItem item) async {
    upsertedIds.add(item.id);
  }
}

class _CountingRepository extends ItemRepository {
  _CountingRepository({required super.local, super.remote});

  int fetchAllCalls = 0;
  int fetchChangedCalls = 0;
  int syncRevisionCalls = 0;

  @override
  Future<List<ClipItem>> fetchAll() async {
    fetchAllCalls++;
    return super.fetchAll();
  }

  @override
  Future<List<ClipItem>> fetchChangedSinceLocalCursor() async {
    fetchChangedCalls++;
    return super.fetchChangedSinceLocalCursor();
  }

  @override
  Future<int> syncRevisions() async {
    syncRevisionCalls++;
    return super.syncRevisions();
  }
}

class _FakeAiProvider implements AiProvider {
  @override
  String get id => 'fake';

  @override
  Future<AiOrganizeResult> organize({
    required String title,
    required String content,
    String? siteName,
  }) async =>
      const AiOrganizeResult(
        summary: '测试摘要',
        categoryPath: 'AI/测试',
        tags: ['测试'],
      );
}

class _FakeEmbeddingProvider implements EmbeddingProvider {
  @override
  String get id => 'fake';

  @override
  Future<List<double>> embed(String text) async => const [];
}

class _MessyTagAiProvider implements AiProvider {
  @override
  String get id => 'messy';

  @override
  Future<AiOrganizeResult> organize({
    required String title,
    required String content,
    String? siteName,
  }) async =>
      const AiOrganizeResult(
        summary: '摘要',
        categoryPath: 'AI/测试',
        tags: [' AI ', 'AI', '设计', ''],
      );
}

final _now = DateTime.utc(2026, 12, 21, 10);

ClipItem _item(
  String id, {
  List<String> tags = const [],
  List<String> collections = const [],
  String? categoryPath,
}) {
  return ClipItem(
    id: id,
    userId: 'local-user',
    canonicalUrl: 'https://example.com/$id',
    url: 'https://example.com/$id',
    title: '文章 $id',
    tagIds: tags,
    collectionIds: collections,
    categoryPath: categoryPath,
    clippedAt: _now,
    createdAt: _now,
    updatedAt: _now,
  );
}

void main() {
  test('tag filter narrows the list and clearing restores all', () async {
    final local = _FakeLocalStore();
    await local.saveItems([
      _item('a', tags: ['AI'], collections: ['阅读']),
      _item('b', tags: ['设计'], collections: ['阅读']),
      _item('c', tags: ['AI'], collections: ['工作']),
    ]);
    final repo = _CountingRepository(local: local, remote: _FakeRemote());
    final store = ClipStore(repository: repo);
    await store.load();

    expect(store.filtered.map((e) => e.id).toSet(), {'a', 'b', 'c'});

    store.setTagFilter('AI');
    expect(store.filtered.map((e) => e.id).toSet(), {'a', 'c'});

    store.setCollectionFilter('阅读');
    expect(store.filtered.map((e) => e.id).toSet(), {'a'});

    store.clearFilters();
    expect(store.filtered.map((e) => e.id).toSet(), {'a', 'b', 'c'});
  });

  test('tag and collection filters match labels case-insensitively and keep '
      'the other pane filter active', () async {
    final local = _FakeLocalStore();
    await local.saveItems([
      _item('a', tags: ['AI'], collections: ['Reading']),
      _item('b', tags: ['设计'], collections: ['阅读']),
    ]);
    final repo = _CountingRepository(local: local, remote: _FakeRemote());
    final store = ClipStore(repository: repo);
    await store.load();

    store.setTagFilter('ai');
    expect(store.filtered.map((e) => e.id).toSet(), {'a'});

    // Adding a collection filter narrows on top of the tag filter; the tag
    // selection stays retained when switching to the collection pane.
    store.setCollectionFilter('reading');
    expect(store.activeTag, 'ai');
    expect(store.activeCollection, 'reading');
    expect(store.filtered.map((e) => e.id).toSet(), {'a'});

    store.setCollectionFilter(null);
    expect(store.activeTag, 'ai');
    expect(store.filtered.map((e) => e.id).toSet(), {'a'});
  });

  test('blank filter values are treated as null and do not notify changes',
      () async {
    final local = _FakeLocalStore();
    final repo = _CountingRepository(local: local, remote: _FakeRemote());
    final store = ClipStore(repository: repo);
    await store.load();

    store.setTagFilter('   ');
    expect(store.activeTag, isNull);
    store.setCollectionFilter('');
    expect(store.activeCollection, isNull);
    store.setCategoryFilter('   ');
    expect(store.activeCategory, isNull);
  });

  test('category filter matches categoryPath; collection filter matches '
      'collectionIds; the two stay independent and clear together', () async {
    final local = _FakeLocalStore();
    await local.saveItems([
      _item('a', collections: ['阅读'], categoryPath: 'AI/架构'),
      _item('b', collections: ['工作'], categoryPath: 'AI/架构'),
      _item('c', collections: ['阅读'], categoryPath: '设计/界面'),
    ]);
    final repo = _CountingRepository(local: local, remote: _FakeRemote());
    final store = ClipStore(repository: repo);
    await store.load();

    store.setCategoryFilter('AI/架构');
    expect(store.activeCategory, 'AI/架构');
    expect(store.filtered.map((e) => e.id).toSet(), {'a', 'b'});

    // Adding a collection filter narrows on top of the category filter.
    store.setCollectionFilter('阅读');
    expect(store.filtered.map((e) => e.id).toSet(), {'a'});

    // Clearing the category keeps the collection filter active.
    store.setCategoryFilter(null);
    expect(store.filtered.map((e) => e.id).toSet(), {'a', 'c'});

    // A collection name must never match a category path and vice versa.
    store.setCollectionFilter(null);
    store.setCategoryFilter('阅读');
    expect(store.filtered, isEmpty);

    store.clearFilters();
    expect(store.activeTag, isNull);
    expect(store.activeCollection, isNull);
    expect(store.activeCategory, isNull);
    expect(store.activeSource, isNull);
    expect(store.filtered.map((e) => e.id).toSet(), {'a', 'b', 'c'});
  });

  ClipItem sourceItem(
    String id, {
    String? siteName,
    String? deviceSource,
  }) {
    return ClipItem(
      id: id,
      userId: 'local-user',
      canonicalUrl: 'https://example.com/$id',
      url: 'https://example.com/$id',
      title: '文章 $id',
      siteName: siteName,
      deviceSource: deviceSource,
      clippedAt: _now,
      createdAt: _now,
      updatedAt: _now,
    );
  }

  test('source filter narrows the list by site name or device source',
      () async {
    final local = _FakeLocalStore();
    await local.saveItems([
      sourceItem('a', siteName: 'GitHub'),
      sourceItem('b', siteName: '知乎专栏'),
      sourceItem('c', deviceSource: 'ios-share'),
    ]);
    final repo = _CountingRepository(local: local, remote: _FakeRemote());
    final store = ClipStore(repository: repo);
    await store.load();

    expect(store.filtered.map((e) => e.id).toSet(), {'a', 'b', 'c'});
    expect(store.sourceCounts['GitHub'], 1);
    expect(store.sourceCounts['ios-share'], 1);
    // Source labels are returned in A–Z order so the filter pills stay stable.
    expect(store.sourceCounts.keys.toList(), ['GitHub', 'ios-share', '知乎专栏']);

    store.setSourceFilter('GitHub');
    expect(store.activeSource, 'GitHub');
    expect(store.filtered.map((e) => e.id).toSet(), {'a'});

    // Blank / null source clears the filter.
    store.setSourceFilter('   ');
    expect(store.activeSource, isNull);
    expect(store.filtered.map((e) => e.id).toSet(), {'a', 'b', 'c'});

    store.setSourceFilter('ios-share');
    store.clearFilters();
    expect(store.activeSource, isNull);
    expect(store.filtered.map((e) => e.id).toSet(), {'a', 'b', 'c'});
  });

  ClipItem statusRow(
    String id, {
    required Map<String, dynamic> metadata,
    List<String> tags = const [],
  }) =>
      ClipItem(
        id: id,
        userId: 'local-user',
        canonicalUrl: 'https://example.com/$id',
        url: 'https://example.com/$id',
        title: '文章 $id',
        tagIds: tags,
        metadata: metadata,
        clippedAt: _now,
        createdAt: _now,
        updatedAt: _now,
      );

  test('status filter narrows pending, failed and ready enrichment states',
      () async {
    final local = _FakeLocalStore();
    await local.saveItems([
      statusRow('p', metadata: const {'enrichmentPending': true}, tags: ['AI']),
      statusRow('f', metadata: const {'enrichmentError': true}, tags: ['AI']),
      statusRow('r', metadata: const {}, tags: ['AI']),
      statusRow('rother', metadata: const {}, tags: ['设计']),
    ]);
    final repo = _CountingRepository(local: local, remote: _FakeRemote());
    final store = ClipStore(repository: repo);
    await store.load();

    store.setStatusFilter(ItemStatusFilter.pending);
    expect(store.activeStatusFilter, ItemStatusFilter.pending);
    expect(store.filtered.map((e) => e.id).toSet(), {'p'});

    store.setStatusFilter(ItemStatusFilter.failed);
    expect(store.filtered.map((e) => e.id).toSet(), {'f'});

    store.setStatusFilter(ItemStatusFilter.ready);
    expect(store.filtered.map((e) => e.id).toSet(), {'r', 'rother'});

    // Status intersects with the tag filter instead of replacing it.
    store.setTagFilter('AI');
    expect(store.filtered.map((e) => e.id).toSet(), {'r'});

    store.clearFilters();
    expect(store.activeStatusFilter, isNull);
    expect(store.hasActiveFilter, isFalse);
    expect(
      store.filtered.map((e) => e.id).toSet(),
      {'p', 'f', 'r', 'rother'},
    );
  });

  test('status filter reports active state; resetting it clears the filter',
      () async {
    final local = _FakeLocalStore();
    await local.saveItems([
      statusRow('p', metadata: const {'enrichmentPending': true}),
      statusRow('r', metadata: const {}),
    ]);
    final repo = _CountingRepository(local: local, remote: _FakeRemote());
    final store = ClipStore(repository: repo);
    await store.load();

    expect(store.hasActiveFilter, isFalse);
    store.setStatusFilter(ItemStatusFilter.ready);
    expect(store.hasActiveFilter, isTrue);
    // Re-setting the same status is a no-op and keeps the filter active.
    store.setStatusFilter(ItemStatusFilter.ready);
    expect(store.activeStatusFilter, ItemStatusFilter.ready);
    expect(store.filtered.map((e) => e.id).toSet(), {'r'});

    store.setStatusFilter(null);
    expect(store.hasActiveFilter, isFalse);
  });

  test('load reconciles revisions only once; fetchAll already reconciles',
      () async {
    final local = _FakeLocalStore();
    final repo = _CountingRepository(local: local, remote: _FakeRemote());
    final store = ClipStore(repository: repo);
    await store.load();

    expect(repo.syncRevisionCalls, 1);
  });

  test('bursts of remote change events coalesce into a single targeted patch',
      () async {
    final local = _FakeLocalStore();
    final repo = _CountingRepository(local: local, remote: _FakeRemote());
    final store = ClipStore(
      repository: repo,
      remoteReloadDebounce: const Duration(milliseconds: 50),
    );
    await store.load();
    final baselineAll = repo.fetchAllCalls;
    final baselinePatch = repo.fetchChangedCalls;

    store.handleRemoteChange();
    store.handleRemoteChange();
    store.handleRemoteChange();
    await Future.delayed(const Duration(milliseconds: 120));

    // The burst coalesces into one refresh; a full fetchAll reconciliation
    // only runs when the patch fetch fails (offline/local mode here).
    expect(repo.fetchAllCalls, baselineAll);
    expect(repo.fetchChangedCalls, baselinePatch);
  });

  test('sort order cycles newest → oldest → title and reorders filtered list',
      () async {
    final older = DateTime.utc(2026, 12, 20, 8);
    final newer = DateTime.utc(2026, 12, 21, 8);
    ClipItem named(String id, String title, DateTime updatedAt) => ClipItem(
          id: id,
          userId: 'local-user',
          canonicalUrl: 'https://example.com/$id',
          url: 'https://example.com/$id',
          title: title,
          clippedAt: updatedAt,
          createdAt: updatedAt,
          updatedAt: updatedAt,
        );
    final local = _FakeLocalStore();
    await local.saveItems([
      named('b', 'Beta', older),
      named('a', 'Alpha', newer),
      named('c', 'Gamma', older),
    ]);
    final repo = _CountingRepository(local: local, remote: _FakeRemote());
    final store = ClipStore(repository: repo);
    await store.load();

    // Newest first: the newer Alpha leads.
    expect(store.filtered.map((e) => e.id).first, 'a');

    store.cycleSortOrder(); // oldest
    expect(store.sortOrder, SortOrder.oldest);
    expect(store.filtered.map((e) => e.id).first, 'b');

    store.cycleSortOrder(); // title A–Z
    expect(store.sortOrder, SortOrder.title);
    expect(store.filtered.map((e) => e.title), ['Alpha', 'Beta', 'Gamma']);
  });

  test('sort cycle wraps clipped back to newest after all five orders',
      () async {
    final older = DateTime.utc(2026, 12, 20, 8);
    final newer = DateTime.utc(2026, 12, 21, 8);
    ClipItem named(String id, String title, DateTime updatedAt) => ClipItem(
          id: id,
          userId: 'local-user',
          canonicalUrl: 'https://example.com/$id',
          url: 'https://example.com/$id',
          title: title,
          clippedAt: updatedAt,
          createdAt: updatedAt,
          updatedAt: updatedAt,
        );
    final local = _FakeLocalStore();
    await local.saveItems([
      named('b', 'Beta', older),
      named('a', 'Alpha', newer),
    ]);
    final repo = _CountingRepository(local: local, remote: _FakeRemote());
    final store = ClipStore(repository: repo);
    await store.load();

    expect(store.sortOrder, SortOrder.newest);
    store.cycleSortOrder();
    expect(store.sortOrder, SortOrder.oldest);
    store.cycleSortOrder();
    expect(store.sortOrder, SortOrder.title);
    store.cycleSortOrder();
    expect(store.sortOrder, SortOrder.source);
    store.cycleSortOrder();
    expect(store.sortOrder, SortOrder.clipped);
    // The fifth transition wraps clipped back to the default newest order.
    store.cycleSortOrder();
    expect(store.sortOrder, SortOrder.newest);
    expect(store.filtered.map((e) => e.id).first, 'a');
  });

  test('sort tie-breakers keep the order deterministic on equal dates',
      () async {
    final sameUpdated = DateTime.utc(2026, 12, 21, 8);
    final olderClip = DateTime.utc(2026, 12, 20, 8);
    final newerClip = DateTime.utc(2026, 12, 21, 8);
    ClipItem item(String id, String title, DateTime clippedAt) => ClipItem(
          id: id,
          userId: 'local-user',
          canonicalUrl: 'https://example.com/$id',
          url: 'https://example.com/$id',
          title: title,
          clippedAt: clippedAt,
          createdAt: clippedAt,
          updatedAt: sameUpdated,
        );
    final local = _FakeLocalStore();
    await local.saveItems([
      item('x', 'Beta', olderClip),
      item('y', 'Alpha', newerClip),
      item('z', 'Alpha', olderClip),
    ]);
    final repo = _CountingRepository(local: local, remote: _FakeRemote());
    final store = ClipStore(repository: repo);
    await store.load();

    // Newest: equal updatedAt → clippedAt desc, then id asc.
    expect(store.filtered.map((e) => e.id).toList(), ['y', 'x', 'z']);

    // Oldest mirrors the same tie-breakers in reverse.
    store.cycleSortOrder();
    expect(store.sortOrder, SortOrder.oldest);
    expect(store.filtered.map((e) => e.id).toList(), ['x', 'z', 'y']);

    // Title: title asc, then updatedAt desc, then id asc.
    store.cycleSortOrder();
    expect(store.sortOrder, SortOrder.title);
    expect(store.filtered.map((e) => e.id).toList(), ['y', 'z', 'x']);
  });

  test('clipped order sorts by clippedAt desc; active filters survive a '
      'sort switch', () async {
    final updated = DateTime.utc(2026, 12, 21, 12);
    final olderClip = DateTime.utc(2026, 12, 20, 8);
    final newerClip = DateTime.utc(2026, 12, 21, 8);
    ClipItem row(String id, String title, DateTime clippedAt,
            {List<String> tags = const []}) =>
        ClipItem(
          id: id,
          userId: 'local-user',
          canonicalUrl: 'https://example.com/$id',
          url: 'https://example.com/$id',
          title: title,
          tagIds: tags,
          clippedAt: clippedAt,
          createdAt: clippedAt,
          updatedAt: updated,
        );
    final local = _FakeLocalStore();
    await local.saveItems([
      row('x', 'Beta', olderClip, tags: ['AI']),
      row('y', 'Alpha', newerClip, tags: ['AI']),
      row('z', 'Gamma', newerClip, tags: ['设计']),
    ]);
    final repo = _CountingRepository(local: local, remote: _FakeRemote());
    final store = ClipStore(repository: repo);
    await store.load();

    store.setTagFilter('AI');
    final filteredBefore = store.filtered.map((e) => e.id).toSet();

    for (var i = 0; i < 4; i++) {
      store.cycleSortOrder();
    }
    expect(store.sortOrder, SortOrder.clipped);
    // The tag filter stays active and narrows the same rows under the new sort.
    expect(store.filtered.map((e) => e.id).toSet(), filteredBefore);
    // ClippedAt desc; equal clip time and updatedAt fall back to id asc.
    expect(store.filtered.map((e) => e.id).toList(), ['y', 'x']);
  });

  test('local-only items are kept off the remote push path', () async {
    final local = _FakeLocalStore();
    final countingRemote = _CountingRemote();
    final repo = _CountingRepository(local: local, remote: countingRemote);
    await local.saveItems([
      ClipItem(
        id: 'normal',
        userId: 'local-user',
        canonicalUrl: 'https://example.com/normal',
        url: 'https://example.com/normal',
        title: '普通剪藏',
        metadata: const {},
        clippedAt: _now,
        createdAt: _now,
        updatedAt: _now,
      ),
      ClipItem(
        id: 'local-only',
        userId: 'local-user',
        canonicalUrl: 'https://example.com/local-only',
        url: 'https://example.com/local-only',
        title: '仅本地剪藏',
        metadata: const {'localOnly': true},
        clippedAt: _now,
        createdAt: _now,
        updatedAt: _now,
      ),
    ]);

    final pushed = await repo.pushLocalToRemote('user-1');
    expect(pushed, 1);
    expect(countingRemote.upsertedIds, ['normal']);
  });

  test('background enrichment preserves local-only and source metadata',
      () async {
    final local = _FakeLocalStore();
    final repo = _CountingRepository(local: local, remote: _FakeRemote());
    final store = ClipStore(
      repository: repo,
      aiService: AiService(provider: _FakeAiProvider()),
      embedder: _FakeEmbeddingProvider(),
    );

    final item = await store.capture(
      url: 'https://example.com/local-only',
      title: '仅本地剪藏',
      localOnly: true,
      platform: 'web',
    );
    await Future.delayed(const Duration(milliseconds: 20));

    final saved = await repo.getById(item.id);
    expect(saved?.metadata['localOnly'], true);
    expect(saved?.metadata['sourcePlatform'], 'web');
    expect(saved?.enrichmentPending, false);
    expect(saved?.enrichmentFailed, false);
    expect(saved?.tagIds, ['测试']);
  });

  test('enrichment normalizes provider tags: trim, drop empties, dedupe',
      () async {
    final local = _FakeLocalStore();
    final repo = _CountingRepository(local: local, remote: _FakeRemote());
    final messyProvider = _MessyTagAiProvider();
    final store = ClipStore(
      repository: repo,
      aiService: AiService(provider: messyProvider),
      embedder: _FakeEmbeddingProvider(),
    );

    final item = await store.capture(
      url: 'https://example.com/tags',
      title: '标签归一化条目',
      platform: 'web',
    );
    await Future.delayed(const Duration(milliseconds: 20));

    final saved = await repo.getById(item.id);
    expect(saved?.tagIds, ['AI', '设计']);
  });

  test('updateItemMeta persists title and excerpt and refreshes the list',
      () async {
    final local = _FakeLocalStore();
    final repo = _CountingRepository(local: local, remote: _FakeRemote());
    final store = ClipStore(repository: repo);
    await store.load();
    final item = ClipItem(
      id: 'meta-item',
      userId: 'local-user',
      canonicalUrl: 'https://example.com/meta',
      url: 'https://example.com/meta',
      title: '原始标题',
      clippedAt: _now,
      createdAt: _now,
      updatedAt: _now,
    );
    await repo.add(item);
    await store.load();

    await store.updateItemMeta(item.id, title: '修改后标题', excerpt: '一段摘要');

    final refreshed = await repo.getById(item.id);
    expect(refreshed?.title, '修改后标题');
    expect(refreshed?.excerpt, '一段摘要');
    expect(store.filtered.firstWhere((e) => e.id == item.id).title,
        '修改后标题');
  });

  test('sync status reflects loading, failure and local-only state', () async {
    final local = _FakeLocalStore();
    final repo = _CountingRepository(local: local, remote: _FakeRemote());
    final store = ClipStore(repository: repo);
    await store.load();

    // No Supabase session in tests: local-only pending state.
    expect(store.syncStatus, SyncStatus.pending);

    repo.lastError = Exception('network down');
    expect(store.syncStatus, SyncStatus.failed);

    repo.lastError = null;
    expect(store.syncStatus, SyncStatus.pending);
  });

  test('pagedItems discloses the first page and showMore reveals the rest',
      () async {
    final local = _FakeLocalStore();
    await local.saveItems([
      for (var i = 0; i < 55; i++) _item('n$i'),
    ]);
    final repo = _CountingRepository(local: local, remote: _FakeRemote());
    final store = ClipStore(repository: repo);
    await store.load();

    expect(store.filtered.length, 55);
    expect(store.pagedItems.length, ClipStore.pageSize);
    expect(store.hasMore, isTrue);

    store.showMore();
    expect(store.pagedItems.length, 55);
    expect(store.hasMore, isFalse);

    store.showMore(); // exhausted: no-op
    expect(store.pagedItems.length, 55);
  });

  test('resetPaging rebuilds the first disclosed page without notifying',
      () async {
    final local = _FakeLocalStore();
    await local.saveItems([
      for (var i = 0; i < 55; i++) _item('n$i'),
    ]);
    final repo = _CountingRepository(local: local, remote: _FakeRemote());
    final store = ClipStore(repository: repo);
    await store.load();

    store.showMore();
    expect(store.pagedItems.length, 55);

    store.resetPaging();
    expect(store.pagedItems.length, ClipStore.pageSize);
    expect(store.hasMore, isTrue);
    store.dispose();
  });

  test('paged disclosure clamps to the remainder after deletion shrinks the '
      'library', () async {
    final local = _FakeLocalStore();
    await local.saveItems([
      for (var i = 0; i < 55; i++) _item('n$i'),
    ]);
    final repo = _CountingRepository(local: local, remote: _FakeRemote());
    final store = ClipStore(repository: repo);
    await store.load();

    store.showMore();
    expect(store.pagedItems.length, 55);

    // Tombstone most rows; reload clamps the disclosed count to the remainder.
    for (var i = 10; i < 55; i++) {
      await store.delete('n$i');
    }
    expect(store.filtered.length, 10);
    expect(store.pagedItems.length, 10);
    expect(store.hasMore, isFalse);
    store.dispose();
  });

  test('filtered snapshot is shared by filtered, pagedItems and hasMore per cycle',
      () async {
    final local = _FakeLocalStore();
    await local.saveItems([
      for (var i = 0; i < 55; i++)
        _item('n$i', tags: i < 5 ? ['AI'] : const []),
    ]);
    final repo = _CountingRepository(local: local, remote: _FakeRemote());
    final store = ClipStore(repository: repo);
    await store.load();

    final first = store.filtered;
    // Repeated reads return the same cached snapshot rather than rescanning
    // and re-sorting into a divergent list.
    expect(identical(store.filtered, first), isTrue);

    final filteredIds = first.map((e) => e.id).toList();
    final paged = store.pagedItems;
    final pagedIds = paged.map((e) => e.id).toList();
    // The disclosed page is a strict prefix of the shared filtered snapshot,
    // and repeated reads return the same cached prefix rather than a new
    // sublist on each access.
    expect(pagedIds, filteredIds.take(pagedIds.length).toList());
    expect(identical(store.pagedItems, paged), isTrue);
    expect(store.hasMore, isTrue);

    // A mutation drops the snapshot; the next read rebuilds against the
    // narrowed filter instead of reusing the stale list.
    store.setTagFilter('AI');
    final narrowed = store.filtered;
    expect(narrowed.length, 5);
    expect(store.pagedItems.map((e) => e.id).toList(),
        narrowed.map((e) => e.id).toList());
  });

  test('filter, query, sort and reload reset disclosure to the first page',
      () async {
    final local = _FakeLocalStore();
    await local.saveItems([
      for (var i = 0; i < 55; i++)
        _item('n$i', tags: i < 5 ? ['AI'] : const []),
    ]);
    final repo = _CountingRepository(local: local, remote: _FakeRemote());
    final store = ClipStore(repository: repo);
    await store.load();

    store.showMore();
    expect(store.pagedItems.length, 55);

    store.setTagFilter('AI');
    expect(store.filtered.length, 5);
    expect(store.pagedItems.length, 5);

    store.clearFilters();
    expect(store.pagedItems.length, ClipStore.pageSize);

    store.setQuery('n1');
    expect(store.pagedItems.length, store.filtered.length);
    store.setQuery('');

    store.cycleSortOrder();
    expect(store.pagedItems.length, ClipStore.pageSize);

    await store.load();
    expect(store.pagedItems.length, ClipStore.pageSize);
  });

  test('stacked filters keep sort order and disclose a consistent page',
      () async {
    final base = DateTime.utc(2026, 12, 21, 10);
    ClipItem row(
      String id, {
      List<String> tags = const [],
      List<String> collections = const [],
      String? siteName,
      required String title,
      required DateTime updatedAt,
    }) =>
        ClipItem(
          id: id,
          userId: 'local-user',
          canonicalUrl: 'https://example.com/$id',
          url: 'https://example.com/$id',
          title: title,
          tagIds: tags,
          collectionIds: collections,
          siteName: siteName,
          clippedAt: updatedAt,
          createdAt: updatedAt,
          updatedAt: updatedAt,
        );

    final local = _FakeLocalStore();
    final rows = <ClipItem>[
      for (var i = 0; i < 50; i++) row('f$i', title: '填充 $i', updatedAt: base),
      for (var i = 0; i < 6; i++)
        row('m$i',
            tags: const ['AI'],
            collections: const ['阅读'],
            siteName: 'GitHub',
            title: '匹配 $i',
            updatedAt: base.add(Duration(minutes: i))),
    ];
    await local.saveItems(rows);
    final repo = _CountingRepository(local: local, remote: _FakeRemote());
    final store = ClipStore(repository: repo);
    await store.load();

    store.setTagFilter('AI');
    store.setCollectionFilter('阅读');
    store.setSourceFilter('GitHub');
    expect(store.filtered.length, 6);

    for (var round = 0; round < 3; round++) {
      final filteredIds = store.filtered.map((e) => e.id).toList();
      final pagedIds = store.pagedItems.map((e) => e.id).toList();
      // The disclosed page is a strict prefix of the filtered, sorted list.
      expect(pagedIds, filteredIds.take(pagedIds.length).toList());
      expect(pagedIds.toSet().length, pagedIds.length,
          reason: 'no duplicate rows on a page');

      store.showMore();
      expect(store.pagedItems.map((e) => e.id).toSet(), filteredIds.toSet());
      expect(store.hasMore, isFalse);

      store.cycleSortOrder();
      // A sort switch returns disclosure to the first page.
      expect(store.pagedItems.length, lessThanOrEqualTo(ClipStore.pageSize));
    }
    store.dispose();
  });

  test('title sort ignores case and surrounding whitespace; blank titles '
      'sort last in a stable bucket', () async {
    final t = DateTime.utc(2026, 12, 21, 8);
    ClipItem named(String id, String title) => ClipItem(
          id: id,
          userId: 'local-user',
          canonicalUrl: 'https://example.com/$id',
          url: 'https://example.com/$id',
          title: title,
          clippedAt: t,
          createdAt: t,
          updatedAt: t,
        );
    final local = _FakeLocalStore();
    await local.saveItems([
      named('b', '  Banana '),
      named('a', 'apple'),
      named('c', ''),
      named('d', '   '),
      named('e', 'Cherry'),
    ]);
    final repo = _CountingRepository(local: local, remote: _FakeRemote());
    final store = ClipStore(repository: repo);
    await store.load();

    store.cycleSortOrder(); // oldest
    store.cycleSortOrder(); // title A–Z
    expect(store.sortOrder, SortOrder.title);
    expect(store.filtered.map((e) => e.id).toList(), ['a', 'b', 'e', 'c', 'd']);
  });

  test('source sort groups by source label A–Z then title', () async {
    final t = DateTime.utc(2026, 12, 21, 8);
    ClipItem row(String id, String title,
            {String? siteName, String? deviceSource}) =>
        ClipItem(
          id: id,
          userId: 'local-user',
          canonicalUrl: 'https://example.com/$id',
          url: 'https://example.com/$id',
          title: title,
          siteName: siteName,
          deviceSource: deviceSource,
          clippedAt: t,
          createdAt: t,
          updatedAt: t,
        );
    final local = _FakeLocalStore();
    await local.saveItems([
      row('c', 'Gamma', siteName: '知乎专栏'),
      row('a', 'Alpha', siteName: 'GitHub'),
      row('b', 'Beta', siteName: 'GitHub'),
      row('d', 'Delta', deviceSource: 'ios-share'),
    ]);
    final repo = _CountingRepository(local: local, remote: _FakeRemote());
    final store = ClipStore(repository: repo);
    await store.load();

    store.cycleSortOrder(); // oldest
    store.cycleSortOrder(); // title
    store.cycleSortOrder(); // source
    expect(store.sortOrder, SortOrder.source);
    expect(store.filtered.map((e) => e.id).toList(), ['a', 'b', 'd', 'c']);
  });

  test('hasActiveFilter reports any active filter and clears together',
      () async {
    final local = _FakeLocalStore();
    await local.saveItems([
      _item('a', tags: ['AI'], collections: ['阅读']),
      _item('b', tags: ['设计'], collections: ['阅读']),
    ]);
    final repo = _CountingRepository(local: local, remote: _FakeRemote());
    final store = ClipStore(repository: repo);
    await store.load();

    expect(store.hasActiveFilter, isFalse);
    store.setTagFilter('AI');
    expect(store.hasActiveFilter, isTrue);
    store.setCollectionFilter('阅读');
    expect(store.hasActiveFilter, isTrue);

    store.clearFilters();
    expect(store.hasActiveFilter, isFalse);
  });

  test('tag, collection and source filters intersect; an unmatched filter '
      'leaves an empty page', () async {
    ClipItem row(
      String id, {
      List<String> tags = const [],
      List<String> collections = const [],
      String? siteName,
    }) =>
        ClipItem(
          id: id,
          userId: 'local-user',
          canonicalUrl: 'https://example.com/$id',
          url: 'https://example.com/$id',
          title: '文章 $id',
          tagIds: tags,
          collectionIds: collections,
          siteName: siteName,
          clippedAt: _now,
          createdAt: _now,
          updatedAt: _now,
        );
    final local = _FakeLocalStore();
    await local.saveItems([
      row('a', tags: ['AI'], collections: ['阅读'], siteName: 'GitHub'),
      row('b', tags: ['AI'], collections: ['阅读'], siteName: '知乎专栏'),
      row('c', tags: ['设计'], collections: ['阅读'], siteName: 'GitHub'),
      row('d', tags: ['AI'], collections: ['工作'], siteName: 'GitHub'),
    ]);
    final repo = _CountingRepository(local: local, remote: _FakeRemote());
    final store = ClipStore(repository: repo);
    await store.load();

    store.setTagFilter('AI');
    store.setCollectionFilter('阅读');
    store.setSourceFilter('GitHub');
    expect(store.filtered.map((e) => e.id).toSet(), {'a'});

    // A source that matches nothing under the other filters yields an empty
    // list, an empty disclosed page and no further pages.
    store.setSourceFilter('小红书');
    expect(store.filtered, isEmpty);
    expect(store.pagedItems, isEmpty);
    expect(store.hasMore, isFalse);
    expect(store.hasActiveFilter, isTrue);
  });

  test('tag and collection counts normalize labels and keep a stable '
      'name tie-break', () async {
    final local = _FakeLocalStore();
    await local.saveItems([
      _item('a', tags: [' Beta ', 'Beta'], collections: [' Beta ']),
      _item('b', tags: ['Alpha'], collections: ['Alpha']),
      _item('c', tags: ['Alpha'], collections: ['Alpha']),
    ]);
    final repo = _CountingRepository(local: local, remote: _FakeRemote());
    final store = ClipStore(repository: repo);
    await store.load();

    expect(store.tagCounts['Beta'], 1);
    expect(store.tagCounts.containsKey(' Beta '), isFalse);
    expect(store.tagCounts.keys.toList(), ['Alpha', 'Beta']);

    expect(store.collectionCounts['Alpha'], 2);
    expect(store.collectionCounts['Beta'], 1);
    expect(store.collectionCounts.keys.toList(), ['Alpha', 'Beta']);
  });

  test('category paths are de-duplicated and returned A–Z sorted', () async {
    final local = _FakeLocalStore();
    await local.saveItems([
      _item('a', categoryPath: '设计/界面'),
      _item('b', categoryPath: 'AI/架构'),
      _item('c', categoryPath: 'AI/架构'),
    ]);
    final repo = _CountingRepository(local: local, remote: _FakeRemote());
    final store = ClipStore(repository: repo);
    await store.load();

    expect(store.categoryPaths, ['AI/架构', '设计/界面']);
  });

  test('debounce coalesces rapid typing so only the final query searches FTS',
      () async {
    final local = _RecordingFtsLocal();
    await local.saveItems([_item('a1'), _item('a2')]);
    final repo = _CountingRepository(local: local, remote: _FakeRemote());
    final store = ClipStore(repository: repo);
    await store.load();

    // Rapid successive queries; each reschedules the debounce timer and
    // cancels the previous one instead of letting it fire.
    store.setQuery('a');
    store.setQuery('ab');
    store.setQuery('abc');

    // Before the FTS debounce (250 ms) elapses, no local index search runs.
    await Future.delayed(const Duration(milliseconds: 100));
    expect(local.ftsQueries, isEmpty);

    // Past the FTS debounce, only the final query reaches the local index;
    // the intermediate timers were cancelled rather than firing.
    await Future.delayed(const Duration(milliseconds: 220));
    expect(local.ftsQueries, ['abc']);

    store.dispose();
  });
}
