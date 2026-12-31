import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:pickclip/core/env.dart';
import 'package:pickclip/data/local/local_store.dart';
import 'package:pickclip/data/models/clip_item.dart';
import 'package:pickclip/data/models/item_revision.dart';
import 'package:pickclip/data/remote/remote_item_store.dart';
import 'package:pickclip/data/remote/supabase_items_api.dart'
    show SemanticMatch;
import 'package:pickclip/data/repositories/item_repository.dart';
import 'package:pickclip/services/ai/ai_provider.dart';
import 'package:pickclip/services/ai/ai_result.dart';
import 'package:pickclip/services/ai/ai_service.dart';
import 'package:pickclip/services/ai/embedding_provider.dart';
import 'package:pickclip/state/clip_store.dart';

class _FakeLocalStore extends LocalStore {
  final Map<String, ClipItem> _rows = {};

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
  Future<void> delete(String id) async => _rows.remove(id);

  @override
  Future<void> saveRevision(ItemRevision revision) async {}

  @override
  Future<List<ItemRevision>> loadRevisions(String itemId) async => [];

  @override
  Future<void> deleteRevisions(String itemId) async {}

  @override
  Future<List<String>> searchFts(String query, {int limit = 50}) async =>
      const [];
}

class _FakeRemote extends RemoteItemStore {
  int embeddingUpserts = 0;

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
  }) async {
    embeddingUpserts++;
  }

  @override
  Future<List<SemanticMatch>> semanticSearch({
    required List<double> queryEmbedding,
    int matchCount = 20,
    double minSimilarity = 0.35,
  }) async => [];

  @override
  Future<void> upsertRevision(ItemRevision revision) async {}

  @override
  Future<List<ItemRevision>> fetchRevisions() async => [];
}

class _FakeAiProvider implements AiProvider {
  @override
  String get id => 'fake';

  @override
  Future<AiOrganizeResult> organize({
    required String title,
    required String content,
    String? siteName,
  }) async => const AiOrganizeResult(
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

class _ThrowingEmbeddingProvider implements EmbeddingProvider {
  @override
  String get id => 'throwing-embed';

  @override
  Future<List<double>> embed(String text) async =>
      throw FormatException('embedder unavailable');
}

/// Throws on the first [throwCount] embed calls, then returns a valid
/// vector; lets a standalone embedding job recover within the queue budget.
class _HangingEmbeddingProvider implements EmbeddingProvider {
  _HangingEmbeddingProvider(this.gate);

  final Completer<List<double>> gate;

  @override
  String get id => 'hanging-embed';

  @override
  Future<List<double>> embed(String text) => gate.future;
}

class _LimitedThrowingEmbeddingProvider implements EmbeddingProvider {
  _LimitedThrowingEmbeddingProvider(this.throwCount);

  final int throwCount;
  int calls = 0;

  @override
  String get id => 'limited-throwing-embed';

  @override
  Future<List<double>> embed(String text) async {
    calls++;
    if (calls <= throwCount) throw FormatException('embedder unavailable');
    return List<double>.filled(Env.cloudEmbeddingDims, 0.1);
  }
}

/// Returns a valid cloud-dimension vector so the standalone embedding job
/// reaches the remote embedding upsert path.
class _ValidEmbeddingProvider implements EmbeddingProvider {
  @override
  String get id => 'valid-embed';

  @override
  Future<List<double>> embed(String text) async =>
      List<double>.filled(Env.cloudEmbeddingDims, 0.1);
}

class _EmptyAiProvider implements AiProvider {
  @override
  String get id => 'empty';

  @override
  Future<AiOrganizeResult> organize({
    required String title,
    required String content,
    String? siteName,
  }) async => AiOrganizeResult.empty();
}

class _ThrowingAiProvider implements AiProvider {
  @override
  String get id => 'throwing';

  @override
  Future<AiOrganizeResult> organize({
    required String title,
    required String content,
    String? siteName,
  }) async => throw FormatException('organizer unavailable');
}

/// Throws on the first [throwCount] organize calls, then succeeds; lets a
/// job exhaust the retry budget once and succeed on an explicit requeue.
class _LimitedThrowingAiProvider implements AiProvider {
  _LimitedThrowingAiProvider(this.throwCount);

  final int throwCount;
  int calls = 0;

  @override
  String get id => 'limited-throwing';

  @override
  Future<AiOrganizeResult> organize({
    required String title,
    required String content,
    String? siteName,
  }) async {
    calls++;
    if (calls <= throwCount) throw FormatException('organizer unavailable');
    return const AiOrganizeResult(
      summary: '测试摘要',
      categoryPath: 'AI/测试',
      tags: ['测试'],
    );
  }
}

/// Holds its organizer future on a gate so submitted enrichment jobs stay
/// active and any overflow jobs stay pending; a test can verify that dispose
/// releases the waiting queue without interrupting the active jobs.
class _HangingAiProvider implements AiProvider {
  _HangingAiProvider(this.gate);

  final Completer<AiOrganizeResult> gate;

  @override
  String get id => 'hanging';

  @override
  Future<AiOrganizeResult> organize({
    required String title,
    required String content,
    String? siteName,
  }) => gate.future;
}

ClipItem _seed(
  String id, {
  Map<String, dynamic> metadata = const {},
  List<String> tagIds = const [],
  String? categoryPath,
  String? excerpt,
}) {
  final now = DateTime.utc(2026, 12, 21, 10);
  return ClipItem(
    id: id,
    userId: 'local-user',
    canonicalUrl: 'https://example.com/$id',
    url: 'https://example.com/$id',
    title: '文章 $id',
    content: '正文 $id',
    excerpt: excerpt,
    categoryPath: categoryPath,
    tagIds: tagIds,
    metadata: metadata,
    clippedAt: now,
    createdAt: now,
    updatedAt: now,
  );
}

ClipStore _store(_FakeLocalStore local) => ClipStore(
  repository: ItemRepository(local: local, remote: _FakeRemote()),
  aiService: AiService(provider: _FakeAiProvider()),
  embedder: _FakeEmbeddingProvider(),
);

void main() {
  test(
    'load() re-enqueues an item left pending by a previous session',
    () async {
      final local = _FakeLocalStore();
      final item = _seed(
        'pending-1',
        metadata: const {'enrichmentPending': true},
      );
      await local.saveItems([item]);

      final store = _store(local);
      await store.load();
      // Allow the detached enrichment job to run against the fake provider.
      await Future.delayed(const Duration(milliseconds: 30));

      final saved = await local.loadItems();
      final reloaded = saved.firstWhere((e) => e.id == item.id);
      expect(reloaded.enrichmentPending, isFalse);
      expect(reloaded.enrichmentFailed, isFalse);
      expect(reloaded.excerpt, '测试摘要');
      store.dispose();
    },
  );

  test(
    'retryFailedEnrichment clears the failure marker and requeues the item',
    () async {
      final local = _FakeLocalStore();
      final item = _seed(
        'failed-1',
        metadata: const {'enrichmentPending': false, 'enrichmentError': true},
      );
      await local.saveItems([item]);

      final store = _store(local);
      await store.load();

      final retried = await store.retryFailedEnrichment();
      expect(retried, 1);

      var saved = await local.loadItems();
      var reloaded = saved.firstWhere((e) => e.id == item.id);
      expect(reloaded.enrichmentFailed, isFalse);
      expect(reloaded.enrichmentPending, isTrue);

      await Future.delayed(const Duration(milliseconds: 30));
      saved = await local.loadItems();
      reloaded = saved.firstWhere((e) => e.id == item.id);
      expect(reloaded.enrichmentPending, isFalse);
      expect(reloaded.excerpt, '测试摘要');
      store.dispose();
    },
  );

  test('retryFailedEnrichment returns zero when nothing failed', () async {
    final local = _FakeLocalStore();
    await local.saveItems([_seed('ok-1')]);
    final store = _store(local);
    await store.load();

    expect(await store.retryFailedEnrichment(), 0);
    store.dispose();
  });

  test('retryEnrichmentForItem clears only the selected persisted failure',
      () async {
    final local = _FakeLocalStore();
    final failed = _seed(
      'single-enrich-fail',
      metadata: const {
        'enrichmentError': true,
        'enrichmentErrorDetail': 'organizer unavailable',
      },
    );
    final healthy = _seed('single-enrich-ok');
    await local.saveItems([failed, healthy]);
    final store = _store(local);
    await store.load();

    expect(await store.retryEnrichmentForItem('missing'), isFalse);
    expect(await store.retryEnrichmentForItem(healthy.id), isFalse);
    expect(await store.retryEnrichmentForItem(failed.id), isTrue);

    final saved =
        (await local.loadItems()).firstWhere((e) => e.id == failed.id);
    expect(saved.enrichmentFailed, isFalse);
    expect(saved.enrichmentPending, isTrue);
    expect(saved.enrichmentErrorDetail, isEmpty);
    expect(store.enrichmentFailureMessage(failed.id), isNull);
    store.dispose();
  });

  test('retains failed job id and failure message, cleared on retry', () async {
    final local = _FakeLocalStore();
    final item = _seed('fail-1', metadata: const {'enrichmentPending': true});
    await local.saveItems([item]);

    final store = ClipStore(
      repository: ItemRepository(local: local, remote: _FakeRemote()),
      aiService: AiService(provider: _LimitedThrowingAiProvider(3)),
      embedder: _FakeEmbeddingProvider(),
    );
    await store.load();

    // Wait for the bounded retry budget to exhaust.
    final start = DateTime.now();
    while (store.enrichmentFailedCount == 0 &&
        DateTime.now().difference(start) < const Duration(seconds: 2)) {
      await Future.delayed(const Duration(milliseconds: 50));
    }

    expect(store.enrichmentFailedCount, 1);
    expect(store.enrichmentFailedIds, ['fail-1']);
    expect(
      store.enrichmentFailureMessage('fail-1'),
      contains('organizer unavailable'),
    );
    expect(store.enrichmentFailureMessage('missing'), isNull);

    final saved = await local.loadItems();
    final reloaded = saved.firstWhere((e) => e.id == item.id);
    expect(reloaded.enrichmentFailed, isTrue);
    expect(reloaded.enrichmentPending, isFalse);
    // The failure reason persists on the item metadata and survives reload.
    expect(reloaded.enrichmentErrorDetail, contains('organizer unavailable'));

    final retried = await store.retryFailedEnrichment();
    expect(retried, 1);
    expect(store.enrichmentFailedIds, isEmpty);
    expect(store.enrichmentFailureMessage('fail-1'), isNull);

    final afterRetry = (await local.loadItems()).firstWhere(
      (e) => e.id == item.id,
    );
    expect(afterRetry.enrichmentErrorDetail, isEmpty);

    // Let the requeued job finish before disposing so its completion
    // callback does not notify a disposed store.
    await Future.delayed(const Duration(milliseconds: 80));
    store.dispose();
  });

  test(
    'clearFailedEnrichment drops a retained failure without requeuing it',
    () async {
      final local = _FakeLocalStore();
      final item = _seed(
        'fail-clear',
        metadata: const {'enrichmentPending': true},
      );
      await local.saveItems([item]);

      final store = ClipStore(
        repository: ItemRepository(local: local, remote: _FakeRemote()),
        aiService: AiService(provider: _ThrowingAiProvider()),
        embedder: _FakeEmbeddingProvider(),
      );
      await store.load();

      final start = DateTime.now();
      while (store.enrichmentFailedCount == 0 &&
          DateTime.now().difference(start) < const Duration(seconds: 2)) {
        await Future.delayed(const Duration(milliseconds: 50));
      }

      expect(store.enrichmentFailedCount, 1);
      expect(store.enrichmentFailedIds, ['fail-clear']);

      expect(store.clearFailedEnrichment('fail-clear'), isTrue);
      expect(store.enrichmentFailedCount, 0);
      expect(store.enrichmentFailedIds, isEmpty);
      expect(store.enrichmentFailureMessage('fail-clear'), isNull);
      expect(store.clearFailedEnrichment('fail-clear'), isFalse);

      // Queue dismissal leaves the persisted item failure marker untouched.
      final saved = await local.loadItems();
      final reloaded = saved.firstWhere((e) => e.id == item.id);
      expect(reloaded.enrichmentFailed, isTrue);
      await Future.delayed(const Duration(milliseconds: 80));
      store.dispose();
    },
  );

  test('clearAllFailedEnrichment empties every retained failure', () async {
    final local = _FakeLocalStore();
    final item = _seed(
      'fail-clear-all',
      metadata: const {'enrichmentPending': true},
    );
    await local.saveItems([item]);

    final store = ClipStore(
      repository: ItemRepository(local: local, remote: _FakeRemote()),
      aiService: AiService(provider: _ThrowingAiProvider()),
      embedder: _FakeEmbeddingProvider(),
    );
    await store.load();

    final start = DateTime.now();
    while (store.enrichmentFailedCount == 0 &&
        DateTime.now().difference(start) < const Duration(seconds: 2)) {
      await Future.delayed(const Duration(milliseconds: 50));
    }

    expect(store.enrichmentFailedCount, 1);
    store.clearAllFailedEnrichment();
    expect(store.enrichmentFailedCount, 0);
    expect(store.enrichmentFailedIds, isEmpty);
    expect(store.enrichmentFailureMessage('fail-clear-all'), isNull);
    await Future.delayed(const Duration(milliseconds: 80));
    store.dispose();
  });

  test(
    'cancelEnrichment returns false for an unknown id on an idle store',
    () async {
      final local = _FakeLocalStore();
      final store = _store(local);
      await store.load();

      expect(store.cancelEnrichment('nope'), isFalse);
      expect(store.enrichmentFailedIds, isEmpty);
      expect(store.enrichmentFailureMessage('nope'), isNull);
      store.dispose();
    },
  );

  test(
    'embedding cancel rejects unknown ids and exposes empty job id lists',
    () async {
      final local = _FakeLocalStore();
      final store = _store(local);
      await store.load();

      expect(store.cancelEmbedding('missing'), isFalse);
      expect(store.embeddingPendingIds, isEmpty);
      expect(store.embeddingActiveIds, isEmpty);
      expect(store.enrichmentPendingIds, isEmpty);
      expect(store.enrichmentActiveIds, isEmpty);
      store.dispose();
    },
  );

  test(
    'enrichment pending and active id lists expose jobs in queue order',
    () async {
      final local = _FakeLocalStore();
      await local.saveItems([
        _seed('hang-1', metadata: const {'enrichmentPending': true}),
        _seed('hang-2', metadata: const {'enrichmentPending': true}),
        _seed('hang-3', metadata: const {'enrichmentPending': true}),
      ]);
      final gate = Completer<AiOrganizeResult>();
      final remote = _FakeRemote();
      final store = ClipStore(
        repository: ItemRepository(local: local, remote: remote),
        aiService: AiService(provider: _HangingAiProvider(gate)),
        embedder: _FakeEmbeddingProvider(),
      );
      await store.load();

      // Two worker slots are active; the third job waits behind them.
      expect(store.enrichmentActiveCount, 2);
      expect(store.enrichmentPendingCount, 1);
      expect(store.enrichmentActiveIds.toSet(), {'hang-1', 'hang-2'});
      expect(store.enrichmentPendingIds, ['hang-3']);

      gate.complete(
        const AiOrganizeResult(
          summary: '摘要',
          categoryPath: 'AI/测试',
          tags: ['测试'],
        ),
      );
      await Future.delayed(const Duration(milliseconds: 30));
      store.dispose();
    },
  );

  test(
    'empty AI result keeps existing tags and category instead of wiping them',
    () async {
      final local = _FakeLocalStore();
      final item = _seed(
        'empty-ai-1',
        tagIds: ['手工'],
        categoryPath: '收藏/待读',
        metadata: const {'enrichmentPending': true},
      );
      await local.saveItems([item]);

      final store = ClipStore(
        repository: ItemRepository(local: local, remote: _FakeRemote()),
        aiService: AiService(provider: _EmptyAiProvider()),
        embedder: _FakeEmbeddingProvider(),
      );
      await store.load();
      // Allow the detached enrichment job to run against the empty provider.
      await Future.delayed(const Duration(milliseconds: 30));

      final saved = await local.loadItems();
      final reloaded = saved.firstWhere((e) => e.id == item.id);
      expect(reloaded.tagIds, ['手工']);
      expect(reloaded.categoryPath, '收藏/待读');
      expect(reloaded.enrichmentPending, isFalse);
      expect(reloaded.enrichmentFailed, isFalse);
      store.dispose();
    },
  );

  test(
    'empty summary keeps the existing excerpt and skips empty embeddings',
    () async {
      final local = _FakeLocalStore();
      final remote = _FakeRemote();
      final item = _seed(
        'empty-summary-1',
        excerpt: '原有离线摘录',
        metadata: const {'enrichmentPending': true},
      );
      await local.saveItems([item]);

      final store = ClipStore(
        repository: ItemRepository(local: local, remote: remote),
        aiService: AiService(provider: _EmptyAiProvider()),
        embedder: _FakeEmbeddingProvider(),
      );
      await store.load();
      // Allow the detached enrichment job to finish against the empty provider.
      await Future.delayed(const Duration(milliseconds: 30));

      final saved = await local.loadItems();
      final reloaded = saved.firstWhere((e) => e.id == item.id);
      expect(reloaded.excerpt, '原有离线摘录');
      expect(reloaded.enrichmentPending, isFalse);
      expect(reloaded.enrichmentFailed, isFalse);
      // Empty embedding vector must not reach the remote upsert path.
      expect(remote.embeddingUpserts, 0);
      store.dispose();
    },
  );

  test('embedding failure keeps the persisted AI result and does not mark '
      'enrichment failed', () async {
    final local = _FakeLocalStore();
    final remote = _FakeRemote();
    final item = _seed(
      'embed-fail-1',
      metadata: const {'enrichmentPending': true},
    );
    await local.saveItems([item]);

    final store = ClipStore(
      repository: ItemRepository(local: local, remote: remote),
      aiService: AiService(provider: _FakeAiProvider()),
      embedder: _ThrowingEmbeddingProvider(),
    );
    await store.load();
    // Allow the detached enrichment job to run against the failing embedder.
    await Future.delayed(const Duration(milliseconds: 30));

    final saved = await local.loadItems();
    final reloaded = saved.firstWhere((e) => e.id == item.id);

    // AI organize result is persisted despite the vectorization failure.
    expect(reloaded.excerpt, '测试摘要');
    expect(reloaded.tagIds, ['测试']);
    expect(reloaded.enrichmentPending, isFalse);
    // The item is not reported as an enrichment failure; only an
    // embedding-only detail is recorded for a later vector pass.
    expect(reloaded.enrichmentFailed, isFalse);
    expect(reloaded.enrichmentErrorDetail, isEmpty);
    expect(reloaded.embeddingErrorDetail, contains('embedder unavailable'));
    expect(store.enrichmentFailedCount, 0);
    expect(store.enrichmentFailedIds, isEmpty);
    // The throwing embedder never produced a vector, so nothing reached
    // the remote embedding upsert.
    expect(remote.embeddingUpserts, 0);
    store.dispose();
  });

  test('capture persists the item locally first and keeps a pending marker '
      'while the enrichment job is queued', () async {
    final local = _FakeLocalStore();
    final remote = _FakeRemote();
    final store = ClipStore(
      repository: ItemRepository(local: local, remote: remote),
      aiService: AiService(provider: _FakeAiProvider()),
      embedder: _FakeEmbeddingProvider(),
    );
    await store.load();

    final item = await store.capture(
      url: 'https://example.com/local-first',
      title: '本地先入库条目',
      content: '待整理正文',
      platform: 'web',
    );

    // Local-first: the row is already persisted and listed before enrichment
    // settles, and the pending marker marks it as awaiting organization.
    final persisted = (await local.loadItems()).firstWhere(
      (e) => e.id == item.id,
    );
    expect(store.items.any((e) => e.id == item.id), isTrue);
    expect(persisted.enrichmentPending, isTrue);
    expect(persisted.enrichmentFailed, isFalse);
    expect(persisted.enrichmentErrorDetail, isEmpty);
    // The background queue holds the job, either running or waiting to run.
    expect(
      store.enrichmentPendingCount + store.enrichmentActiveCount,
      greaterThan(0),
    );

    // Let the detached enrichment finish; the pending marker clears and the
    // organizer summary lands on the item.
    await Future.delayed(const Duration(milliseconds: 30));
    final settled = (await local.loadItems()).firstWhere(
      (e) => e.id == item.id,
    );
    expect(settled.enrichmentPending, isFalse);
    expect(settled.enrichmentFailed, isFalse);
    expect(settled.excerpt, '测试摘要');
    store.dispose();
  });

  test(
    'dispose releases waiting enrichment jobs while active jobs finish',
    () async {
      final local = _FakeLocalStore();
      await local.saveItems([
        _seed('hang-1', metadata: const {'enrichmentPending': true}),
        _seed('hang-2', metadata: const {'enrichmentPending': true}),
        _seed('hang-3', metadata: const {'enrichmentPending': true}),
      ]);
      final gate = Completer<AiOrganizeResult>();
      final remote = _FakeRemote();
      final store = ClipStore(
        repository: ItemRepository(local: local, remote: remote),
        aiService: AiService(provider: _HangingAiProvider(gate)),
        embedder: _FakeEmbeddingProvider(),
      );
      await store.load();

      // Two worker slots are active; the third job waits in the pending queue.
      expect(store.enrichmentActiveCount, 2);
      expect(store.enrichmentPendingCount, greaterThan(0));

      // Dispose must cancel waiting jobs so the detached queue does not keep
      // overflow work alive after the store has been released.
      store.dispose();
      expect(store.enrichmentPendingCount, 0);

      // Release the active jobs; their detached completion must not throw.
      gate.complete(
        const AiOrganizeResult(
          summary: '摘要',
          categoryPath: 'AI/测试',
          tags: ['测试'],
        ),
      );
      await Future.delayed(const Duration(milliseconds: 30));
    },
  );

  test('embedding failure exhausts the standalone queue budget and is retained '
      'for explicit retry without failing enrichment', () async {
    final local = _FakeLocalStore();
    final remote = _FakeRemote();
    final item = _seed(
      'embed-retain-1',
      metadata: const {'enrichmentPending': true},
    );
    await local.saveItems([item]);

    final store = ClipStore(
      repository: ItemRepository(local: local, remote: remote),
      aiService: AiService(provider: _FakeAiProvider()),
      embedder: _ThrowingEmbeddingProvider(),
    );
    await store.load();

    // Wait for the embedding queue's bounded retry budget to exhaust.
    final start = DateTime.now();
    while (store.embeddingFailedCount == 0 &&
        DateTime.now().difference(start) < const Duration(seconds: 2)) {
      await Future.delayed(const Duration(milliseconds: 50));
    }

    expect(store.embeddingFailedCount, 1);
    expect(store.embeddingFailedIds, ['embed-retain-1']);
    expect(
      store.embeddingFailureMessage('embed-retain-1'),
      contains('embedder unavailable'),
    );
    expect(store.embeddingFailureMessage('missing'), isNull);

    // The AI pipeline is unaffected: organizer result persisted, item not an
    // enrichment failure, and nothing reached the vector upsert.
    expect(store.enrichmentFailedCount, 0);
    expect(remote.embeddingUpserts, 0);
    var saved = await local.loadItems();
    var reloaded = saved.firstWhere((e) => e.id == item.id);
    expect(reloaded.enrichmentFailed, isFalse);
    expect(reloaded.enrichmentErrorDetail, isEmpty);
    expect(reloaded.embeddingErrorDetail, contains('embedder unavailable'));

    // Explicit retry clears the persisted detail and requeues the embedding
    // job under a fresh attempt budget.
    final retried = await store.retryFailedEmbedding();
    expect(retried, 1);
    expect(store.embeddingFailedIds, isEmpty);

    saved = await local.loadItems();
    reloaded = saved.firstWhere((e) => e.id == item.id);
    expect(reloaded.embeddingErrorDetail, isEmpty);

    await Future.delayed(const Duration(milliseconds: 80));
    store.dispose();
  });

  test(
    'dispose releases retained enrichment and embedding failure records',
    () async {
      // Enrichment queue retained failure is dropped when the store disposes.
      final localA = _FakeLocalStore();
      await localA.saveItems([
        _seed('fail-a', metadata: const {'enrichmentPending': true}),
      ]);
      final storeA = ClipStore(
        repository: ItemRepository(local: localA, remote: _FakeRemote()),
        aiService: AiService(provider: _ThrowingAiProvider()),
        embedder: _FakeEmbeddingProvider(),
      );
      await storeA.load();

      var start = DateTime.now();
      while (storeA.enrichmentFailedCount == 0 &&
          DateTime.now().difference(start) < const Duration(seconds: 2)) {
        await Future.delayed(const Duration(milliseconds: 50));
      }
      expect(storeA.enrichmentFailedCount, 1);

      storeA.dispose();
      expect(storeA.enrichmentFailedIds, isEmpty);
      expect(storeA.enrichmentFailedCount, 0);

      // Embedding queue retained failure is dropped on the same dispose path.
      final localB = _FakeLocalStore();
      await localB.saveItems([
        _seed('fail-b', metadata: const {'enrichmentPending': true}),
      ]);
      final storeB = ClipStore(
        repository: ItemRepository(local: localB, remote: _FakeRemote()),
        aiService: AiService(provider: _FakeAiProvider()),
        embedder: _ThrowingEmbeddingProvider(),
      );
      await storeB.load();

      start = DateTime.now();
      while (storeB.embeddingFailedCount == 0 &&
          DateTime.now().difference(start) < const Duration(seconds: 2)) {
        await Future.delayed(const Duration(milliseconds: 50));
      }
      expect(storeB.embeddingFailedCount, 1);

      storeB.dispose();
      expect(storeB.embeddingFailedIds, isEmpty);
      expect(storeB.embeddingFailedCount, 0);
    },
  );

  test(
    'retryFailedEmbedding returns zero when no vectorization failed',
    () async {
      final local = _FakeLocalStore();
      await local.saveItems([_seed('ok-embed-1')]);
      final store = _store(local);
      await store.load();

      expect(await store.retryFailedEmbedding(), 0);
      store.dispose();
    },
  );

  test('retryEmbeddingForItem clears only the selected vector failure',
      () async {
    final local = _FakeLocalStore();
    final failed = _seed(
      'single-embed-fail',
      metadata: const {
        'embeddingPending': false,
        'embeddingErrorDetail': 'embedder unavailable',
      },
    );
    final healthy = _seed('single-embed-ok');
    await local.saveItems([failed, healthy]);
    final store = _store(local);
    await store.load();

    expect(await store.retryEmbeddingForItem('missing'), isFalse);
    expect(await store.retryEmbeddingForItem(healthy.id), isFalse);
    expect(await store.retryEmbeddingForItem(failed.id), isTrue);

    final saved =
        (await local.loadItems()).firstWhere((e) => e.id == failed.id);
    expect(saved.embeddingErrorDetail, isEmpty);
    expect(saved.embeddingPending, isTrue);
    expect(store.embeddingFailureMessage(failed.id), isNull);
    store.dispose();
  });

  test('a recovering embedder succeeds on a later queue attempt and clears '
      'the persisted embedding detail', () async {
    final local = _FakeLocalStore();
    final remote = _FakeRemote();
    final item = _seed(
      'embed-recover-1',
      metadata: const {'enrichmentPending': true},
    );
    await local.saveItems([item]);

    final store = ClipStore(
      repository: ItemRepository(local: local, remote: remote),
      aiService: AiService(provider: _FakeAiProvider()),
      embedder: _LimitedThrowingEmbeddingProvider(1),
    );
    await store.load();

    final start = DateTime.now();
    while (remote.embeddingUpserts == 0 &&
        DateTime.now().difference(start) < const Duration(seconds: 2)) {
      await Future.delayed(const Duration(milliseconds: 50));
    }

    expect(remote.embeddingUpserts, greaterThan(0));
    expect(store.embeddingFailedCount, 0);

    final saved = await local.loadItems();
    final reloaded = saved.firstWhere((e) => e.id == item.id);
    expect(reloaded.embeddingErrorDetail, isEmpty);
    expect(reloaded.enrichmentFailed, isFalse);
    await Future.delayed(const Duration(milliseconds: 30));
    store.dispose();
  });

  test('load() re-enqueues an item left embeddingPending by a previous session',
      () async {
    final local = _FakeLocalStore();
    final remote = _FakeRemote();
    final item = _seed(
      'embed-pending-1',
      metadata: const {'embeddingPending': true},
    );
    await local.saveItems([item]);

    final store = ClipStore(
      repository: ItemRepository(local: local, remote: remote),
      aiService: AiService(provider: _FakeAiProvider()),
      embedder: _ValidEmbeddingProvider(),
    );
    await store.load();
    // Allow the detached vectorization job to run against the valid embedder.
    await Future.delayed(const Duration(milliseconds: 30));

    final saved = await local.loadItems();
    final reloaded = saved.firstWhere((e) => e.id == item.id);
    expect(reloaded.embeddingPending, isFalse);
    expect(reloaded.embeddingErrorDetail, isEmpty);
    expect(remote.embeddingUpserts, greaterThan(0));
    store.dispose();
  });

  test('retryFailedEmbedding restores the pending marker for the requeued job',
      () async {
    final local = _FakeLocalStore();
    final item = _seed(
      'embed-retry-pending-1',
      metadata: const {'embeddingPending': true},
    );
    await local.saveItems([item]);

    final store = ClipStore(
      repository: ItemRepository(local: local, remote: _FakeRemote()),
      aiService: AiService(provider: _FakeAiProvider()),
      embedder: _ThrowingEmbeddingProvider(),
    );
    await store.load();

    final start = DateTime.now();
    while (store.embeddingFailedCount == 0 &&
        DateTime.now().difference(start) < const Duration(seconds: 2)) {
      await Future.delayed(const Duration(milliseconds: 50));
    }
    expect(store.embeddingFailedCount, 1);

    final retried = await store.retryFailedEmbedding();
    expect(retried, 1);

    final after = (await local.loadItems()).firstWhere(
      (e) => e.id == item.id,
    );
    expect(after.embeddingPending, isTrue);
    expect(after.embeddingErrorDetail, isEmpty);

    await Future.delayed(const Duration(milliseconds: 80));
    store.dispose();
  });

  test('restored enrichment failures aggregate from metadata and dismiss',
      () async {
    final local = _FakeLocalStore();
    final item = _seed(
      'restored-enrichment-fail',
      metadata: const {
        'enrichmentPending': false,
        'enrichmentError': true,
        'enrichmentErrorDetail': 'organizer unavailable',
      },
    );
    await local.saveItems([item]);

    final store = _store(local);
    await store.load();

    // The in-memory queue is empty after restart, but persisted terminal
    // failures remain visible and recoverable from item metadata.
    expect(store.enrichmentFailedCount, 0);
    expect(store.visibleEnrichmentFailureCount, 1);
    expect(
      store.enrichmentFailureEntries.single.message,
      contains('organizer unavailable'),
    );

    expect(await store.dismissAllEnrichmentFailures(), 1);
    expect(store.visibleEnrichmentFailureCount, 0);

    final dismissed = (await local.loadItems()).single;
    expect(dismissed.enrichmentFailed, isFalse);
    expect(dismissed.enrichmentErrorDetail, isEmpty);

    await store.load();
    expect(store.visibleEnrichmentFailureCount, 0);
    store.dispose();
  });

  test('restored embedding failures aggregate from metadata and dismiss',
      () async {
    final local = _FakeLocalStore();
    final item = _seed(
      'restored-embedding-fail',
      metadata: const {
        'embeddingPending': false,
        'embeddingErrorDetail': 'embedder unavailable',
      },
    );
    await local.saveItems([item]);

    final store = _store(local);
    await store.load();

    expect(store.embeddingFailedCount, 0);
    expect(store.visibleEmbeddingFailureCount, 1);
    expect(
      store.embeddingFailureEntries.single.message,
      contains('embedder unavailable'),
    );

    await store.dismissEmbeddingFailure(item.id);
    expect(store.visibleEmbeddingFailureCount, 0);

    final dismissed = (await local.loadItems()).single;
    expect(dismissed.embeddingErrorDetail, isEmpty);
    expect(dismissed.enrichmentFailed, isFalse);

    await store.load();
    expect(store.visibleEmbeddingFailureCount, 0);
    store.dispose();
  });

  test(
    'delete clears retained AI failure and removes it from the panel',
    () async {
      final local = _FakeLocalStore();
      final item = _seed(
        'delete-enrich-fail',
        metadata: const {'enrichmentPending': true},
      );
      await local.saveItems([item]);

      final store = ClipStore(
        repository: ItemRepository(local: local, remote: _FakeRemote()),
        aiService: AiService(provider: _ThrowingAiProvider()),
        embedder: _FakeEmbeddingProvider(),
      );
      await store.load();

      final start = DateTime.now();
      while (store.enrichmentFailedCount == 0 &&
          DateTime.now().difference(start) < const Duration(seconds: 2)) {
        await Future.delayed(const Duration(milliseconds: 50));
      }
      expect(store.visibleEnrichmentFailureCount, 1);

      await store.delete(item.id);

      expect(store.enrichmentFailedCount, 0);
      expect(store.enrichmentFailedIds, isEmpty);
      expect(store.enrichmentFailureEntries, isEmpty);
      expect(store.visibleEnrichmentFailureCount, 0);
      expect(store.items, isEmpty);
      final deleted = (await local.loadItems()).single;
      expect(deleted.isDeleted, isTrue);
      expect(
        deleted.enrichmentFailed,
        isTrue,
        reason: 'soft-deleted metadata is retained for tombstone sync',
      );
      store.dispose();
    },
  );

  test(
    'delete clears retained embedding failure and removes it from panel',
    () async {
      final local = _FakeLocalStore();
      final item = _seed(
        'delete-embed-fail',
        metadata: const {'enrichmentPending': true},
      );
      await local.saveItems([item]);

      final store = ClipStore(
        repository: ItemRepository(local: local, remote: _FakeRemote()),
        aiService: AiService(provider: _FakeAiProvider()),
        embedder: _ThrowingEmbeddingProvider(),
      );
      await store.load();

      final start = DateTime.now();
      while (store.embeddingFailedCount == 0 &&
          DateTime.now().difference(start) < const Duration(seconds: 2)) {
        await Future.delayed(const Duration(milliseconds: 50));
      }
      expect(store.visibleEmbeddingFailureCount, 1);

      await store.delete(item.id);

      expect(store.embeddingFailedCount, 0);
      expect(store.embeddingFailedIds, isEmpty);
      expect(store.embeddingFailureEntries, isEmpty);
      expect(store.visibleEmbeddingFailureCount, 0);
      expect(store.items, isEmpty);
      store.dispose();
    },
  );

  test(
    'remote purge hides a queue failure retained for a deleted item',
    () async {
      final local = _FakeLocalStore();
      final item = _seed(
        'remote-purge-fail',
        metadata: const {'enrichmentPending': true},
      );
      await local.saveItems([item]);

      final store = ClipStore(
        repository: ItemRepository(local: local, remote: _FakeRemote()),
        aiService: AiService(provider: _ThrowingAiProvider()),
        embedder: _FakeEmbeddingProvider(),
      );
      await store.load();

      final start = DateTime.now();
      while (store.enrichmentFailedCount == 0 &&
          DateTime.now().difference(start) < const Duration(seconds: 2)) {
        await Future.delayed(const Duration(milliseconds: 50));
      }
      expect(store.visibleEnrichmentFailureCount, 1);

      // The deletion feed hard-purges the local row after the remote tombstone
      // is confirmed; the in-memory queue may settle slightly later.
      await local.delete(item.id);
      await store.load();

      expect(store.items, isEmpty);
      expect(store.visibleEnrichmentFailureCount, 0);
      expect(store.enrichmentFailureEntries, isEmpty);
      store.dispose();
    },
  );

  test(
    'deleting an active AI job prevents a late failure from being retained',
    () async {
      final local = _FakeLocalStore();
      final item = _seed(
        'active-ai-delete',
        metadata: const {'enrichmentPending': true},
      );
      await local.saveItems([item]);
      final gate = Completer<AiOrganizeResult>();
      final store = ClipStore(
        repository: ItemRepository(local: local, remote: _FakeRemote()),
        aiService: AiService(provider: _HangingAiProvider(gate)),
        embedder: _FakeEmbeddingProvider(),
      );
      await store.load();
      expect(store.enrichmentActiveCount, 1);

      await store.delete(item.id);
      gate.complete(
        const AiOrganizeResult(
          summary: '迟到的摘要',
          categoryPath: 'AI/测试',
          tags: ['测试'],
        ),
      );
      await Future.delayed(const Duration(milliseconds: 80));

      expect(store.enrichmentFailedCount, 0);
      expect(store.visibleEnrichmentFailureCount, 0);
      final saved = (await local.loadItems()).single;
      expect(saved.isDeleted, isTrue);
      expect(
        saved.excerpt,
        isNull,
        reason: 'a deleted item must not be resurrected by a late AI result',
      );
      store.dispose();
    },
  );

  test(
    'deleting an active embedding job prevents a late failure from retained',
    () async {
      final local = _FakeLocalStore();
      final item = _seed(
        'active-embed-delete',
        metadata: const {'enrichmentPending': true},
      );
      await local.saveItems([item]);
      final gate = Completer<List<double>>();
      final store = ClipStore(
        repository: ItemRepository(local: local, remote: _FakeRemote()),
        aiService: AiService(provider: _FakeAiProvider()),
        embedder: _HangingEmbeddingProvider(gate),
      );
      await store.load();

      final start = DateTime.now();
      while (store.embeddingActiveCount == 0 &&
          DateTime.now().difference(start) < const Duration(seconds: 2)) {
        await Future.delayed(const Duration(milliseconds: 20));
      }
      expect(store.embeddingActiveCount, 1);

      await store.delete(item.id);
      gate.complete(List<double>.filled(Env.cloudEmbeddingDims, 0.1));
      await Future.delayed(const Duration(milliseconds: 80));

      expect(store.embeddingFailedCount, 0);
      expect(store.visibleEmbeddingFailureCount, 0);
      final saved = (await local.loadItems()).single;
      expect(saved.isDeleted, isTrue);
      expect(saved.embeddingErrorDetail, isEmpty);
      store.dispose();
    },
  );

}
