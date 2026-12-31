import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pickclip/data/local/local_store.dart';
import 'package:pickclip/data/models/clip_item.dart';
import 'package:pickclip/data/models/item_revision.dart';
import 'package:pickclip/data/repositories/item_repository.dart';
import 'package:pickclip/features/sync/sync_export_page.dart';
import 'package:pickclip/services/import_export/import_queue.dart';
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

Future<ClipStore> _makeStore() async {
  final repo = ItemRepository(local: _FakeLocalStore());
  return ClipStore(repository: repo);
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

class _FakeEmbedder implements EmbeddingProvider {
  @override
  String get id => 'fake';

  @override
  Future<List<double>> embed(String text) async => const [];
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

class _ThrowingEmbedder implements EmbeddingProvider {
  @override
  String get id => 'throwing-embed';

  @override
  Future<List<double>> embed(String text) async =>
      throw FormatException('embedder unavailable');
}

class _RecordingStore extends ClipStore {
  _RecordingStore({super.repository, super.aiService, super.embedder});

  bool retryEnrichmentCalled = false;
  bool retryEmbeddingCalled = false;

  @override
  Future<int> retryFailedEnrichment() async {
    retryEnrichmentCalled = true;
    // Do not call super: the widget test only verifies the button wiring;
    // requeue and retained-record lifecycle are covered at the store layer.
    return 0;
  }

  @override
  Future<int> retryFailedEmbedding() async {
    retryEmbeddingCalled = true;
    // Do not call super: keep the widget test free of queue timers; the
    // embedding requeue lifecycle is covered at the store layer.
    return 0;
  }
}

class _RecordingImportStore extends ClipStore {
  _RecordingImportStore({super.repository});

  bool retryImportCalled = false;
  bool clearImportCalled = false;
  bool cancelPendingCalled = false;

  @override
  List<ImportEntry> get importPendingEntries => [
    ImportEntry(
      id: 'https://example.com/waiting',
      canonicalUrl: 'https://example.com/waiting',
      title: '等待条目',
      sourceFile: 'links.txt',
      sourceIndex: 0,
    ),
  ];

  @override
  bool cancelImportPending(String canonicalUrl) {
    cancelPendingCalled = true;
    return true;
  }

  @override
  int get importFailedCount => 1;

  @override
  List<ImportEntry> get importFailedEntries => [
    ImportEntry(
      id: 'https://example.com/bad-row',
      canonicalUrl: 'https://example.com/bad-row',
      title: '失败条目',
      sourceFile: 'links.txt',
      sourceIndex: 2,
    ),
  ];

  @override
  String? importFailureMessage(String canonicalUrl) => 'local write rejected';

  @override
  Future<int> retryImportFailed() async {
    retryImportCalled = true;
    return 1;
  }

  @override
  void clearAllImportFailed() {
    clearImportCalled = true;
  }
}

class _RecordingQueueStore extends ClipStore {
  _RecordingQueueStore({super.repository});

  bool enrichmentCancelled = false;
  bool embeddingCancelled = false;
  String? lastEnrichmentCancelId;
  String? lastEmbeddingCancelId;

  @override
  List<String> get enrichmentPendingIds => ['enrich-wait'];

  @override
  List<String> get enrichmentActiveIds => ['enrich-run'];

  @override
  List<String> get embeddingPendingIds => ['embed-wait'];

  @override
  List<String> get embeddingActiveIds => ['embed-run'];

  @override
  bool cancelEnrichment(String itemId) {
    enrichmentCancelled = true;
    lastEnrichmentCancelId = itemId;
    return true;
  }

  @override
  bool cancelEmbedding(String itemId) {
    embeddingCancelled = true;
    lastEmbeddingCancelId = itemId;
    return true;
  }
}

class _GhostIdQueueStore extends ClipStore {
  _GhostIdQueueStore(this.ghostId);

  final String ghostId;

  @override
  List<String> get enrichmentPendingIds => [ghostId];

  @override
  List<String> get enrichmentActiveIds => const [];

  @override
  List<String> get embeddingPendingIds => const [];

  @override
  List<String> get embeddingActiveIds => const [];
}

ClipItem _seedPanelItem(String id) {
  final now = DateTime.utc(2026, 12, 21, 10);
  return ClipItem(
    id: id,
    userId: 'local-user',
    canonicalUrl: 'https://example.com/$id',
    url: 'https://example.com/$id',
    title: '文章 $id',
    content: '正文 $id',
    metadata: const {'enrichmentPending': true},
    clippedAt: now,
    createdAt: now,
    updatedAt: now,
  );
}

void main() {
  testWidgets('sync page renders vault card, import and export sections', (
    tester,
  ) async {
    final store = await _makeStore();
    await tester.pumpWidget(MaterialApp(home: SyncExportPage(store: store)));
    await tester.pumpAndSettle();

    expect(find.text('多端同步与数据导入导出'), findsOneWidget);
    expect(find.text('本地 Vault 与云端同步'), findsOneWidget);
    expect(find.text('多平台数据导入'), findsOneWidget);
    expect(find.text('全量与分类导出'), findsOneWidget);
    expect(find.text('立即同步'), findsOneWidget);

    // Background enrichment queue panel exposes waiting / running / failed
    // counts; an empty store starts idle with all counters at zero.
    expect(find.text('后台 AI 处理状态'), findsOneWidget);
    expect(find.text('待处理'), findsOneWidget);
    expect(find.text('处理中'), findsOneWidget);
    expect(find.text('重试中'), findsOneWidget);
    expect(find.text('失败'), findsOneWidget);
    expect(find.text('空闲'), findsOneWidget);
    expect(find.text('部分条目整理失败，可在列表中重试'), findsNothing);
    expect(find.text('忽略失败'), findsNothing);
    expect(find.text('部分条目向量嵌入失败，可在列表中重试'), findsNothing);
    expect(find.text('重试向量'), findsNothing);
    expect(find.text('WebDAV / 坚果云'), findsOneWidget);
    expect(find.text('S3 / Cloudflare R2 对象存储'), findsOneWidget);
    expect(find.text('局域网直连（LAN）'), findsOneWidget);
    expect(find.text('导出'), findsNWidgets(3));

    store.dispose();
  });

  testWidgets('clear failure button dismisses retained enrichment failures', (
    tester,
  ) async {
    final local = _FakeLocalStore();
    await local.saveItems([_seedPanelItem('panel-fail')]);
    final store = ClipStore(
      repository: ItemRepository(local: local),
      aiService: AiService(provider: _ThrowingAiProvider()),
      embedder: _FakeEmbedder(),
    );
    await store.load();

    var elapsed = Duration.zero;
    while (store.enrichmentFailedCount == 0 &&
        elapsed < const Duration(seconds: 2)) {
      await tester.pump(const Duration(milliseconds: 50));
      elapsed += const Duration(milliseconds: 50);
    }
    expect(store.enrichmentFailedCount, 1);

    await tester.pumpWidget(MaterialApp(home: SyncExportPage(store: store)));
    await tester.pump();
    expect(find.text('忽略失败'), findsOneWidget);

    await tester.ensureVisible(find.text('忽略失败'));
    await tester.tap(find.text('忽略失败'));
    await tester.pumpAndSettle();
    expect(store.visibleEnrichmentFailureCount, 0);
    expect(find.text('忽略失败'), findsNothing);

    store.dispose();
  });

  testWidgets('restored persisted failures show retry and ignore actions', (
    tester,
  ) async {
    final local = _FakeLocalStore();
    final now = DateTime.utc(2026, 12, 21, 10);
    await local.saveItems([
      ClipItem(
        id: 'restored-enrichment',
        userId: 'local-user',
        canonicalUrl: 'https://example.com/enrichment',
        url: 'https://example.com/enrichment',
        title: '整理失败条目',
        content: '正文',
        clippedAt: now,
        createdAt: now,
        updatedAt: now,
        metadata: const {
          'enrichmentError': true,
          'enrichmentErrorDetail': 'organizer unavailable',
        },
      ),
      ClipItem(
        id: 'restored-embedding',
        userId: 'local-user',
        canonicalUrl: 'https://example.com/embedding',
        url: 'https://example.com/embedding',
        title: '向量失败条目',
        content: '正文',
        clippedAt: now,
        createdAt: now,
        updatedAt: now,
        metadata: const {'embeddingErrorDetail': 'embedder unavailable'},
      ),
    ]);
    final store = ClipStore(repository: ItemRepository(local: local));
    await store.load();

    await tester.pumpWidget(MaterialApp(home: SyncExportPage(store: store)));
    await tester.pump();

    expect(store.visibleEnrichmentFailureCount, 1);
    expect(store.visibleEmbeddingFailureCount, 1);
    expect(find.text('organizer unavailable'), findsOneWidget);
    expect(find.text('embedder unavailable'), findsOneWidget);
    expect(find.text('重试失败'), findsOneWidget);
    expect(find.text('忽略失败'), findsNWidgets(2));
    expect(find.text('重试向量'), findsOneWidget);

    store.dispose();
  });

  testWidgets('retry button invokes the store retry action for enrichment '
      'failures', (tester) async {
    final local = _FakeLocalStore();
    await local.saveItems([_seedPanelItem('panel-retry')]);
    final store = _RecordingStore(
      repository: ItemRepository(local: local),
      aiService: AiService(provider: _ThrowingAiProvider()),
      embedder: _FakeEmbedder(),
    );
    await store.load();

    var elapsed = Duration.zero;
    while (store.enrichmentFailedCount == 0 &&
        elapsed < const Duration(seconds: 2)) {
      await tester.pump(const Duration(milliseconds: 50));
      elapsed += const Duration(milliseconds: 50);
    }
    expect(store.enrichmentFailedCount, 1);

    await tester.pumpWidget(MaterialApp(home: SyncExportPage(store: store)));
    await tester.pump();
    expect(find.text('重试失败'), findsOneWidget);
    expect(store.retryEnrichmentCalled, isFalse);

    await tester.ensureVisible(find.text('重试失败'));
    await tester.tap(find.text('重试失败'));
    await tester.pump();

    // The button delegates to the store's existing retry action; the retained
    // record drop and requeue lifecycle are covered at the store layer.
    expect(store.retryEnrichmentCalled, isTrue);

    store.dispose();
  });

  testWidgets('retry button invokes the store retry action for embedding '
      'failures', (tester) async {
    final local = _FakeLocalStore();
    await local.saveItems([_seedPanelItem('panel-embed-retry')]);
    final store = _RecordingStore(
      repository: ItemRepository(local: local),
      aiService: AiService(provider: _FakeAiProvider()),
      embedder: _ThrowingEmbedder(),
    );
    await store.load();

    var elapsed = Duration.zero;
    while (store.embeddingFailedCount == 0 &&
        elapsed < const Duration(seconds: 2)) {
      await tester.pump(const Duration(milliseconds: 50));
      elapsed += const Duration(milliseconds: 50);
    }
    expect(store.embeddingFailedCount, 1);
    // AI organization is unaffected by the vectorization outage.
    expect(store.enrichmentFailedCount, 0);

    await tester.pumpWidget(MaterialApp(home: SyncExportPage(store: store)));
    await tester.pump();
    expect(find.text('重试向量'), findsOneWidget);
    expect(store.retryEmbeddingCalled, isFalse);

    await tester.ensureVisible(find.text('重试向量'));
    await tester.tap(find.text('重试向量'));
    await tester.pump();

    // The button delegates to the store's existing embedding retry action;
    // retained-record drop and requeue are covered at the store layer.
    expect(store.retryEmbeddingCalled, isTrue);

    store.dispose();
  });

  testWidgets('import failure panel wires retry and clear to the store', (
    tester,
  ) async {
    final store = _RecordingImportStore(
      repository: ItemRepository(local: _FakeLocalStore()),
    );
    await tester.pumpWidget(MaterialApp(home: SyncExportPage(store: store)));
    await tester.pump();

    expect(find.text('失败 1 条记录，可重试或清除'), findsOneWidget);
    expect(find.textContaining('links.txt#2'), findsOneWidget);
    expect(find.text('重试导入'), findsOneWidget);
    expect(find.text('清除导入记录'), findsOneWidget);
    expect(store.retryImportCalled, isFalse);

    expect(find.textContaining('links.txt#0'), findsOneWidget);
    expect(find.byTooltip('取消该记录'), findsOneWidget);
    expect(store.cancelPendingCalled, isFalse);
    await tester.ensureVisible(find.byTooltip('取消该记录'));
    await tester.tap(find.byTooltip('取消该记录'));
    await tester.pump();
    expect(store.cancelPendingCalled, isTrue);

    await tester.ensureVisible(find.text('重试导入'));
    await tester.tap(find.text('重试导入'));
    await tester.pump();
    expect(store.retryImportCalled, isTrue);

    await tester.ensureVisible(find.text('清除导入记录'));
    await tester.tap(find.text('清除导入记录'));
    await tester.pump();
    expect(store.clearImportCalled, isTrue);

    store.dispose();
  });

  testWidgets('queue panel lists pending and active jobs and delegates '
      'pending cancel to the matching store queue', (tester) async {
    final local = _FakeLocalStore();
    final seeds = [
      'enrich-wait',
      'enrich-run',
      'embed-wait',
      'embed-run',
    ].map(_seedPanelItem).toList();
    await local.saveItems(seeds);
    final store = _RecordingQueueStore(
      repository: ItemRepository(local: local),
    );
    await store.load();

    await tester.pumpWidget(MaterialApp(home: SyncExportPage(store: store)));
    await tester.pump();

    expect(find.text('文章 enrich-wait'), findsOneWidget);
    expect(find.text('文章 enrich-run'), findsOneWidget);
    expect(find.text('文章 embed-wait'), findsOneWidget);
    expect(find.text('文章 embed-run'), findsOneWidget);
    // Waiting jobs keep a cancel row; active jobs show a running marker only.
    expect(find.byTooltip('取消该记录'), findsNWidgets(2));

    final enrichRunRow = find
        .ancestor(of: find.text('文章 enrich-run'), matching: find.byType(Row))
        .first;
    expect(
      find.descendant(of: enrichRunRow, matching: find.text('处理中')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: enrichRunRow, matching: find.byTooltip('取消该记录')),
      findsNothing,
    );

    final embedRunRow = find
        .ancestor(of: find.text('文章 embed-run'), matching: find.byType(Row))
        .first;
    expect(
      find.descendant(of: embedRunRow, matching: find.text('处理中')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: embedRunRow, matching: find.byTooltip('取消该记录')),
      findsNothing,
    );

    await tester.ensureVisible(find.text('文章 enrich-wait'));
    final enrichWaitRow = find
        .ancestor(of: find.text('文章 enrich-wait'), matching: find.byType(Row))
        .first;
    await tester.tap(
      find.descendant(of: enrichWaitRow, matching: find.byIcon(Icons.close)),
    );
    await tester.pump();
    expect(store.enrichmentCancelled, isTrue);
    expect(store.lastEnrichmentCancelId, 'enrich-wait');
    expect(store.embeddingCancelled, isFalse);

    await tester.ensureVisible(find.text('文章 embed-wait'));
    final embedWaitRow = find
        .ancestor(of: find.text('文章 embed-wait'), matching: find.byType(Row))
        .first;
    await tester.tap(
      find.descendant(of: embedWaitRow, matching: find.byIcon(Icons.close)),
    );
    await tester.pump();
    expect(store.embeddingCancelled, isTrue);
    expect(store.lastEmbeddingCancelId, 'embed-wait');

    store.dispose();
  });

  testWidgets('a missing listed queue job falls back to a short id label', (
    tester,
  ) async {
    final ghost = 'ghost-abcdefghijkl';
    final ghostStore = _GhostIdQueueStore(ghost);
    await tester.pumpWidget(
      MaterialApp(home: SyncExportPage(store: ghostStore)),
    );
    await tester.pump();

    expect(find.text('${ghost.substring(0, 8)}…'), findsOneWidget);
    expect(find.byTooltip('取消该记录'), findsOneWidget);
    ghostStore.dispose();
  });
}
