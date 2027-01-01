import 'dart:async';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:uuid/uuid.dart';

import '../core/env.dart';
import '../core/utils/url_normalizer.dart';
import '../data/models/attachment.dart';
import '../data/models/clip_item.dart';
import '../data/models/highlight.dart';
import '../data/models/item_revision.dart';
import '../data/remote/auth_service.dart';
import '../data/remote/oauth.dart';
import '../data/remote/supabase_client.dart';
import '../data/remote/supabase_items_api.dart';
import '../data/repositories/item_repository.dart';
import '../data/sync/attachment_paths.dart';
import '../services/attachments/attachment_upload_result.dart';
import '../services/background/task_queue.dart';
import '../services/ai/ai_service.dart';
import '../services/ai/embedding_provider.dart';
import '../services/import_export/bookmark_importer.dart';
import '../services/import_export/exporter.dart';
import '../services/import_export/import_attachment_store.dart';
import '../services/import_export/import_file_discovery.dart';
import '../services/import_export/import_queue.dart';
import '../services/import_export/wikilink_resolver.dart';
import '../services/library/library_view_preferences.dart';
import '../services/link_preview/link_fetcher.dart';
import '../services/link_preview/link_metadata.dart';
import '../services/link_preview/preview_outcome.dart';
import '../services/share/share_bridge.dart';
import '../services/share/share_payload.dart';

/// Result of a bulk import: how many were added and how many were skipped
/// as duplicates (already in the library or repeated within the batch).
class ImportResult {
  const ImportResult({
    required this.parsed,
    required this.added,
    required this.skippedDuplicates,
    this.failedItems = 0,
  });

  final int parsed;
  final int added;
  final int skippedDuplicates;

  /// Records that failed after their repository write threw; isolated per
  /// item so a bad row does not abort the rest of the batch.
  final int failedItems;
}

/// Outcome of one file in a multi-file batch import. A file that fails to
/// read or parse keeps its own [error] and does not abort the rest of the
/// batch.
class BatchFileResult {
  const BatchFileResult({
    required this.fileName,
    required this.parsed,
    required this.added,
    required this.skippedDuplicates,
    this.error,
    this.failedItems = 0,
  });

  final String fileName;
  final int parsed;
  final int added;
  final int skippedDuplicates;
  final String? error;

  /// Imported rows in this file whose repository write failed.
  final int failedItems;

  bool get ok => error == null;
}

/// Aggregated result of a multi-file batch import.
class BatchImportResult {
  const BatchImportResult({
    required this.files,
    required this.totalParsed,
    required this.totalAdded,
    required this.totalSkipped,
    required this.failedFiles,
    required this.cancelled,
    this.totalFailedItems = 0,
  });

  final List<BatchFileResult> files;
  final int totalParsed;
  final int totalAdded;
  final int totalSkipped;
  final int failedFiles;
  final bool cancelled;
  final int totalFailedItems;
}

/// Progress callback for [ClipStore.importFromFiles]; [done] counts finished
/// files, [total] is the picked file count, [currentFile] is the file being
/// processed when the callback fires.
typedef BatchImportProgress = void Function(
  int done,
  int total,
  String currentFile,
);

/// Library list sort order.
enum SortOrder { newest, oldest, title, source, clipped }

/// Visible sync state shown in the title-bar status badge.
enum SyncStatus { synced, syncing, pending, failed }

/// Item-level enrichment status used by the library status filter.
/// [ready] means the item is neither awaiting organization nor retained as
/// a failed enrichment job.
enum ItemStatusFilter { pending, failed, ready }

/// A terminal background job failure visible in the queue panel. It can come
/// from the in-memory retry queue or from item metadata persisted before a
/// process restart.
class BackgroundJobFailure {
  const BackgroundJobFailure({required this.id, required this.message});

  final String id;
  final String message;
}

/// Application-level state: item library, search query, auth, AI and IO
/// services.
class ClipStore extends ChangeNotifier {
  ClipStore({
    ItemRepository? repository,
    AuthService? auth,
    AiService? aiService,
    EmbeddingProvider? embedder,
    Exporter? exporter,
    BookmarkImporter? bookmarkImporter,
    ImportAttachmentStore? attachmentStore,
    LinkFetcher? fetcher,
    LibraryViewPreferences? viewPreferences,
    Duration? remoteReloadDebounce,
  }) : _auth = auth ?? AuthService(),
       // ignore: prefer_initializing_formals
       _viewPreferences = viewPreferences,
       _repository =
           repository ?? ItemRepository(remote: ClipStore._defaultRemote()),
       ai = aiService ?? AiService(),
       embedder = embedder ?? const CloudEmbeddingProvider(),
       exporter = exporter ?? Exporter(),
       bookmarkImporter = bookmarkImporter ?? BookmarkImporter(),
       _attachmentStore = attachmentStore ?? ImportAttachmentStore(),
       // ignore: prefer_initializing_formals
       _fetcher = fetcher,
       _remoteReloadDelay =
           remoteReloadDebounce ?? const Duration(milliseconds: 500) {
    _enrichQueue.onChanged = notifyListeners;
    _embeddingQueue.onChanged = notifyListeners;
    _importQueue.onChanged = notifyListeners;
    _authSub = _auth.authStateChanges.listen((_) {
      if (!_loading) load();
    });
  }

  final AuthService _auth;
  final ItemRepository _repository;
  final LinkFetcher? _fetcher;
  final AiService ai;
  final EmbeddingProvider embedder;
  final Exporter exporter;
  final BookmarkImporter bookmarkImporter;
  final ImportAttachmentStore _attachmentStore;
  final Duration _remoteReloadDelay;
  final TaskQueue _enrichQueue = TaskQueue();

  /// Dedicated bounded queue for standalone vectorization retry jobs. Kept
  /// separate from the AI organizer pipeline so an embedding outage never
  /// blocks or fails enrichment; vector failures are retained here for an
  /// explicit later retry.
  final TaskQueue _embeddingQueue = TaskQueue();

  /// Per-record queue for bulk imports: dedup by canonical URL, per-item
  /// failure retention, pending/running counters and explicit retry.
  final ImportQueue _importQueue = ImportQueue();

  /// Resolves Obsidian wikilinks after one or more Markdown notes are available.
  final WikilinkResolver _wikilinkResolver = const WikilinkResolver();

  /// Persists the selected sort order and library filters across restarts.
  final LibraryViewPreferences? _viewPreferences;

  final _uuid = const Uuid();
  List<ClipItem> _items = [];
  String _query = '';
  bool _loading = false;
  bool _disposed = false;
  SortOrder _sortOrder = SortOrder.newest;

  /// Active tag / collection / category filters applied on top of the search
  /// results. Category matches `ClipItem.categoryPath`; collection matches
  /// `ClipItem.collectionIds`; the two are kept independent.
  String? _activeTag;
  String? _activeCollection;
  String? _activeCategory;

  /// Active source filter (site name or capture device source), applied on
  /// top of the tag / collection filters.
  String? _activeSource;

  /// Active enrichment-status filter, intersected with the label/source
  /// filters; null leaves status unrestricted.
  ItemStatusFilter? _activeStatus;

  /// Semantic hits from the last RPC search, itemId -> similarity.
  final Map<String, double> _semanticMatches = {};

  /// Local FTS5 hits from the last debounced search, in rank order.
  List<ClipItem> _ftsResults = [];
  Timer? _searchDebounce;
  Timer? _ftsDebounce;
  Timer? _remoteReloadDebounce;
  int _searchToken = 0;
  int _ftsToken = 0;

  RealtimeChannel? _changesChannel;
  StreamSubscription<AuthState>? _authSub;
  ShareBridge? _shareBridge;
  StreamSubscription<SharePayload>? _shareSub;
  SharePayload? _pendingShare;

  List<ClipItem> get items => List.unmodifiable(_items);

  /// Locates a listed item by id, or null when it is no longer listed.
  ClipItem? itemById(String id) {
    for (final item in _items) {
      if (item.id == id) return item;
    }
    return null;
  }

  String? get activeTag => _activeTag;
  String? get activeCollection => _activeCollection;
  String? get activeCategory => _activeCategory;
  String? get activeSource => _activeSource;
  ItemStatusFilter? get activeStatusFilter => _activeStatus;

  /// True when any tag / collection / category / source / status filter is
  /// active; lets the empty state distinguish "no match under filters" from
  /// an empty library.
  bool get hasActiveFilter =>
      _activeTag != null ||
      _activeCollection != null ||
      _activeCategory != null ||
      _activeSource != null ||
      _activeStatus != null;

  List<ClipItem> get filtered {
    final cached = _filteredCache;
    if (cached != null) return cached;
    final keyword = _repository.search(_items, _query);
    final base = _ftsResults.isEmpty
        ? keyword
        : ItemRepository.mergeFtsResults(_ftsResults, keyword);
    final merged = _semanticMatches.isEmpty
        ? base
        : ItemRepository.mergeSearchResults(
            base,
            _semanticMatches.entries
                .map((e) => SemanticMatch(itemId: e.key, similarity: e.value))
                .toList(),
            _items,
          );
    final computed = _applyFilters(merged);
    _filteredCache = computed;
    return computed;
  }

  /// Rows disclosed per page in paginated lists; the rest load on scroll.
  static const int pageSize = 50;
  int _visibleCount = pageSize;

  /// Cached filtered + sorted snapshot for the current notification cycle.
  /// Rebuilt on the next state mutation; repeated [filtered], [pagedItems]
  /// and [hasMore] reads share one list, so the disclosed page is always a
  /// prefix of the same snapshot and the filter/sort scan runs once per build
  /// instead of once per getter access.
  List<ClipItem>? _filteredCache;

  /// Cached disclosed prefix for the current cycle; rebuilt when the filtered
  /// snapshot or the visible disclosure count changes.
  List<ClipItem>? _pagedCache;

  /// Per-cycle memoization of the full-library label/source aggregations.
  /// These scan every active item on each access and are read multiple times
  /// within one build (sidebar, tags/collections pages, home category row);
  /// they are cleared together with [_filteredCache] on every notification.
  Map<String, int>? _tagCountsCache;
  Map<String, int>? _sourceCountsCache;
  Map<String, int>? _collectionCountsCache;
  List<String>? _categoryPathsCache;

  /// Filtered + sorted list capped at the disclosed page, for paginated lists.
  List<ClipItem> get pagedItems {
    final cached = _pagedCache;
    if (cached != null) return cached;
    final page = filtered.take(_visibleCount).toList();
    _pagedCache = page;
    return page;
  }

  /// Whether more filtered rows remain beyond the disclosed page.
  bool get hasMore => _visibleCount < filtered.length;

  /// Reveals the next page of filtered rows; no-op when exhausted. The
  /// disclosed count is clamped to the current filtered length so a shrink
  /// after deletion can never disclose past the end of the list.
  void showMore() {
    if (!hasMore) return;
    final total = filtered.length;
    final next = (_visibleCount + pageSize).clamp(0, total);
    _visibleCount = next;
    notifyListeners();
  }

  /// Returns disclosure to the first page; call whenever filters, query, sort
  /// or the underlying data reloads.
  void resetPaging() {
    if (_visibleCount != pageSize) _visibleCount = pageSize;
    // Drop the disclosed prefix so the first page is rebuilt against the
    // reset count even when the caller does not notify listeners afterward.
    _pagedCache = null;
  }

  List<ClipItem> _applyFilters(List<ClipItem> source) {
    var result = source;
    final tag = _activeTag;
    if (tag != null) {
      result = result.where((e) => _hasLabel(e.tagIds, tag)).toList();
    }
    final collection = _activeCollection;
    if (collection != null) {
      result = result
          .where((e) => _hasLabel(e.collectionIds, collection))
          .toList();
    }
    final category = _activeCategory;
    if (category != null) {
      result = result.where((e) => e.categoryPath == category).toList();
    }
    final activeSource = _activeSource;
    if (activeSource != null) {
      result = result.where((e) => sourceLabel(e) == activeSource).toList();
    }
    final status = _activeStatus;
    if (status != null) {
      result = result.where((e) {
        switch (status) {
          case ItemStatusFilter.pending:
            return e.enrichmentPending;
          case ItemStatusFilter.failed:
            return e.enrichmentFailed;
          case ItemStatusFilter.ready:
            return !e.enrichmentPending && !e.enrichmentFailed;
        }
      }).toList();
    }
    return _sort(result);
  }

  /// Collation key for title sort: trimmed and lowercased so leading
  /// whitespace and casing do not change the ordering; blank titles collapse
  /// to an empty bucket.
  static String _titleKey(String title) => title.trim().toLowerCase();

  List<ClipItem> _sort(List<ClipItem> source) {
    final list = [...source];
    switch (_sortOrder) {
      case SortOrder.newest:
        list.sort((a, b) {
          final byUpdated = b.updatedAt.compareTo(a.updatedAt);
          if (byUpdated != 0) return byUpdated;
          final byClipped = b.clippedAt.compareTo(a.clippedAt);
          if (byClipped != 0) return byClipped;
          return a.id.compareTo(b.id);
        });
      case SortOrder.oldest:
        list.sort((a, b) {
          final byUpdated = a.updatedAt.compareTo(b.updatedAt);
          if (byUpdated != 0) return byUpdated;
          final byClipped = a.clippedAt.compareTo(b.clippedAt);
          if (byClipped != 0) return byClipped;
          return a.id.compareTo(b.id);
        });
      case SortOrder.title:
        list.sort((a, b) {
          final ka = _titleKey(a.title);
          final kb = _titleKey(b.title);
          // Blank / whitespace-only titles sort last in a stable bucket.
          final blankA = ka.isEmpty;
          final blankB = kb.isEmpty;
          if (blankA != blankB) return blankA ? 1 : -1;
          final byTitle = ka.compareTo(kb);
          if (byTitle != 0) return byTitle;
          final byUpdated = b.updatedAt.compareTo(a.updatedAt);
          if (byUpdated != 0) return byUpdated;
          return a.id.compareTo(b.id);
        });
      case SortOrder.source:
        list.sort((a, b) {
          final bySource = _titleKey(sourceLabel(a))
              .compareTo(_titleKey(sourceLabel(b)));
          if (bySource != 0) return bySource;
          final byTitle = _titleKey(a.title).compareTo(_titleKey(b.title));
          if (byTitle != 0) return byTitle;
          return a.id.compareTo(b.id);
        });
      case SortOrder.clipped:
        // Explicit clip-time order: newest clipped first; updatedAt and id
        // keep the tie-break deterministic when two rows share the clip time.
        list.sort((a, b) {
          final byClipped = b.clippedAt.compareTo(a.clippedAt);
          if (byClipped != 0) return byClipped;
          final byUpdated = b.updatedAt.compareTo(a.updatedAt);
          if (byUpdated != 0) return byUpdated;
          return a.id.compareTo(b.id);
        });
    }
    return list;
  }

  /// Human-readable source label for an item: prefers the site name, then
  /// the capture device source, then a neutral fallback.
  static String sourceLabel(ClipItem item) {
    final site = item.siteName?.trim();
    if (site != null && site.isNotEmpty) return site;
    final device = item.deviceSource?.trim();
    if (device != null && device.isNotEmpty) return device;
    return '未标注来源';
  }

  /// Selects the tag used to narrow the home list; null clears the tag filter.
  void setTagFilter(String? tag) {
    final next = _normalizeFilter(tag);
    if (_activeTag == next) return;
    _activeTag = next;
    resetPaging();
    notifyListeners();
    _persistViewPreferences();
  }

  /// Selects the collection used to narrow the home list; null clears it.
  void setCollectionFilter(String? collection) {
    final next = _normalizeFilter(collection);
    if (_activeCollection == next) return;
    _activeCollection = next;
    resetPaging();
    notifyListeners();
    _persistViewPreferences();
  }

  /// Selects the AI category path used to narrow the home list; null clears
  /// it. Category filtering matches `ClipItem.categoryPath` only and does
  /// not touch the active collection filter.
  void setCategoryFilter(String? path) {
    final next = _normalizeFilter(path);
    if (_activeCategory == next) return;
    _activeCategory = next;
    resetPaging();
    notifyListeners();
    _persistViewPreferences();
  }

  /// Selects the source (site name / device source) used to narrow the
  /// home list; null clears the source filter.
  void setSourceFilter(String? source) {
    final next = _normalizeFilter(source);
    if (_activeSource == next) return;
    _activeSource = next;
    resetPaging();
    notifyListeners();
    _persistViewPreferences();
  }

  /// Selects the enrichment status used to narrow the home list; null
  /// clears the status filter. It intersects with the tag / collection /
  /// category / source filters rather than replacing them.
  void setStatusFilter(ItemStatusFilter? status) {
    if (_activeStatus == status) return;
    _activeStatus = status;
    resetPaging();
    notifyListeners();
    _persistViewPreferences();
  }

  /// Clears tag, collection, category, source and status filters.
  void clearFilters() {
    if (_activeTag == null &&
        _activeCollection == null &&
        _activeCategory == null &&
        _activeSource == null &&
        _activeStatus == null) {
      return;
    }
    _activeTag = null;
    _activeCollection = null;
    _activeCategory = null;
    _activeSource = null;
    _activeStatus = null;
    resetPaging();
    notifyListeners();
    _persistViewPreferences();
  }

  static String? _normalizeFilter(String? value) {
    final trimmed = value?.trim();
    return (trimmed == null || trimmed.isEmpty) ? null : trimmed;
  }

  String get query => _query;
  bool get loading => _loading;

  SortOrder get sortOrder => _sortOrder;

  /// Cycles newest → oldest → title → source → clipped → newest.
  void cycleSortOrder() {
    _sortOrder = switch (_sortOrder) {
      SortOrder.newest => SortOrder.oldest,
      SortOrder.oldest => SortOrder.title,
      SortOrder.title => SortOrder.source,
      SortOrder.source => SortOrder.clipped,
      SortOrder.clipped => SortOrder.newest,
    };
    resetPaging();
    notifyListeners();
    _persistViewPreferences();
  }

  /// Visible sync state for the title-bar badge.
  SyncStatus get syncStatus {
    if (_loading) return SyncStatus.syncing;
    if (_repository.lastError != null) return SyncStatus.failed;
    if (!isSignedIn) return SyncStatus.pending;
    return SyncStatus.synced;
  }

  /// Similarity score (0..1) for item ids from the last semantic search,
  /// empty when semantic search did not run or returned no matches.
  Map<String, double> get semanticScore => Map.unmodifiable(_semanticMatches);

  bool _isActiveLibraryItem(String id) => _items.any((item) => item.id == id);

  /// Background enrichment queue visibility: jobs waiting to run, currently
  /// running, and those that failed after the bounded retry budget.
  int get enrichmentPendingCount => _enrichQueue.pendingCount;
  int get enrichmentActiveCount => _enrichQueue.activeCount;
  int get enrichmentFailedCount => _enrichQueue.failedCount;

  /// Active enrichment jobs that failed at least once and are waiting on or
  /// between retry attempts (backoff interval included).
  int get enrichmentRetryingCount => _enrichQueue.retryingCount;

  /// Ids of enrichment jobs retained after exhausting the retry budget.
  List<String> get enrichmentFailedIds =>
      List.unmodifiable(_enrichQueue.failedJobIds);

  /// Ids of enrichment jobs still waiting in FIFO order.
  List<String> get enrichmentPendingIds =>
      List.unmodifiable(_enrichQueue.pendingJobIds);

  /// Ids of enrichment jobs currently running, in start order.
  List<String> get enrichmentActiveIds =>
      List.unmodifiable(_enrichQueue.activeJobIds);

  /// Retained readable failure message for a failed enrichment job, or null
  /// when the job succeeded, is still queued/running, or was requeued.
  String? enrichmentFailureMessage(String id) =>
      _enrichQueue.failureMessageFor(id);

  /// Enrichment failures persisted on items. Unlike [enrichmentFailedIds],
  /// this survives an app restart because the queue itself is in memory only.
  List<BackgroundJobFailure> get persistedEnrichmentFailures {
    return _items
        .where((item) => item.enrichmentFailed)
        .map(
          (item) => BackgroundJobFailure(
            id: item.id,
            message: item.enrichmentErrorDetail.isEmpty
                ? 'AI 整理失败'
                : item.enrichmentErrorDetail,
          ),
        )
        .toList();
  }

  /// Current-session and restart-recovered enrichment failures, deduplicated
  /// by item id. Queue errors take precedence because they are the latest
  /// attempt's error.
  List<BackgroundJobFailure> get enrichmentFailureEntries {
    final byId = <String, BackgroundJobFailure>{};
    for (final id in _enrichQueue.failedJobIds) {
      // Remote deletion reconciliation can hard-remove a row while its queue
      // failure is still retained. Deleted items must not appear as failures.
      if (!_isActiveLibraryItem(id)) continue;
      byId[id] = BackgroundJobFailure(
        id: id,
        message: enrichmentFailureMessage(id) ?? 'AI 整理失败',
      );
    }
    for (final failure in persistedEnrichmentFailures) {
      byId.putIfAbsent(failure.id, () => failure);
    }
    return byId.values.toList();
  }

  int get visibleEnrichmentFailureCount => enrichmentFailureEntries.length;

  /// Cancels a still-pending enrichment job. Returns true when a waiting job
  /// was removed; an active job cannot be interrupted. The item's pending
  /// marker is cleared, and cancellation is not recorded as an enrichment
  /// failure.
  bool cancelEnrichment(String itemId) {
    final cancelled = _enrichQueue.cancel(itemId);
    if (cancelled) {
      unawaited(_clearPendingMarker(itemId));
    }
    return cancelled;
  }

  /// Drops a retained enrichment failure for [itemId] without requeuing it.
  /// Returns true when a retained failure was removed; persisted item
  /// metadata markers are left untouched.
  bool clearFailedEnrichment(String itemId) => _enrichQueue.clearFailed(itemId);

  /// Drops every retained enrichment failure without requeuing it, leaving
  /// item-level metadata markers untouched.
  void clearAllFailedEnrichment() => _enrichQueue.clearAllFailed();

  /// Dismisses one terminal enrichment failure in both the in-memory queue and
  /// persisted item metadata. The item remains in the library.
  Future<void> dismissEnrichmentFailure(String itemId) async {
    _enrichQueue.clearFailed(itemId);
    final current = await _repository.getById(itemId);
    if (current != null && current.enrichmentFailed) {
      await _repository.update(
        current.copyWith(
          metadata: _mergeMetadata(current, const {
            'enrichmentError': false,
            'enrichmentErrorDetail': '',
          }),
        ),
      );
    }
    await _refreshLocal();
    notifyListeners();
  }

  /// Dismisses all current-session and restart-recovered enrichment failures.
  /// Returns the number of failure records dismissed.
  Future<int> dismissAllEnrichmentFailures() async {
    final ids = enrichmentFailureEntries.map((failure) => failure.id).toSet();
    _enrichQueue.clearAllFailed();
    for (final id in ids) {
      final current = await _repository.getById(id);
      if (current != null && current.enrichmentFailed) {
        await _repository.update(
          current.copyWith(
            metadata: _mergeMetadata(current, const {
              'enrichmentError': false,
              'enrichmentErrorDetail': '',
            }),
          ),
        );
      }
    }
    if (ids.isNotEmpty) {
      await _refreshLocal();
      notifyListeners();
    }
    return ids.length;
  }

  /// Standalone vectorization queue visibility: jobs waiting to run, active
  /// embedding jobs, and those retained after exhausting the retry budget.
  int get embeddingPendingCount => _embeddingQueue.pendingCount;
  int get embeddingActiveCount => _embeddingQueue.activeCount;
  int get embeddingFailedCount => _embeddingQueue.failedCount;

  /// Active embedding jobs that failed at least once and are waiting on or
  /// between retry attempts (backoff interval included).
  int get embeddingRetryingCount => _embeddingQueue.retryingCount;

  /// Ids of vectorization jobs retained after exhausting the retry budget.
  List<String> get embeddingFailedIds =>
      List.unmodifiable(_embeddingQueue.failedJobIds);

  /// Ids of vectorization jobs still waiting in FIFO order.
  List<String> get embeddingPendingIds =>
      List.unmodifiable(_embeddingQueue.pendingJobIds);

  /// Ids of vectorization jobs currently running, in start order.
  List<String> get embeddingActiveIds =>
      List.unmodifiable(_embeddingQueue.activeJobIds);

  /// Retained readable failure message for a failed embedding job, or null
  /// when the job succeeded, is queued/running, or was requeued.
  String? embeddingFailureMessage(String id) =>
      _embeddingQueue.failureMessageFor(id);

  /// Vectorization failures persisted on items, including failures recovered
  /// after an app restart. Pending retries clear the error before submission.
  List<BackgroundJobFailure> get persistedEmbeddingFailures {
    return _items
        .where(
          (item) =>
              !item.embeddingPending && item.embeddingErrorDetail.isNotEmpty,
        )
        .map(
          (item) => BackgroundJobFailure(
            id: item.id,
            message: item.embeddingErrorDetail,
          ),
        )
        .toList();
  }

  /// Current-session and restart-recovered embedding failures, deduplicated
  /// by item id.
  List<BackgroundJobFailure> get embeddingFailureEntries {
    final byId = <String, BackgroundJobFailure>{};
    for (final id in _embeddingQueue.failedJobIds) {
      if (!_isActiveLibraryItem(id)) continue;
      byId[id] = BackgroundJobFailure(
        id: id,
        message: embeddingFailureMessage(id) ?? '向量嵌入失败',
      );
    }
    for (final failure in persistedEmbeddingFailures) {
      byId.putIfAbsent(failure.id, () => failure);
    }
    return byId.values.toList();
  }

  int get visibleEmbeddingFailureCount => embeddingFailureEntries.length;

  /// Cancels a still-pending embedding job. Returns true when a waiting job
  /// was removed; an active job cannot be interrupted. The persisted pending
  /// marker is cleared so the item is not requeued on the next load.
  bool cancelEmbedding(String itemId) {
    final cancelled = _embeddingQueue.cancel(itemId);
    if (cancelled) {
      unawaited(_clearEmbeddingPendingMarker(itemId));
    }
    return cancelled;
  }

  /// Dismisses one terminal embedding failure in both the in-memory queue and
  /// persisted item metadata. The AI summary and tags remain unchanged.
  Future<void> dismissEmbeddingFailure(String itemId) async {
    _embeddingQueue.clearFailed(itemId);
    final current = await _repository.getById(itemId);
    if (current != null && current.embeddingErrorDetail.isNotEmpty) {
      await _repository.update(
        current.copyWith(
          metadata: _mergeMetadata(current, const {'embeddingErrorDetail': ''}),
        ),
      );
    }
    await _refreshLocal();
    notifyListeners();
  }

  /// Dismisses all current-session and restart-recovered embedding failures.
  /// Returns the number of failure records dismissed.
  Future<int> dismissAllEmbeddingFailures() async {
    final ids = embeddingFailureEntries.map((failure) => failure.id).toSet();
    _embeddingQueue.clearAllFailed();
    for (final id in ids) {
      final current = await _repository.getById(id);
      if (current != null && current.embeddingErrorDetail.isNotEmpty) {
        await _repository.update(
          current.copyWith(
            metadata: _mergeMetadata(current, const {
              'embeddingErrorDetail': '',
            }),
          ),
        );
      }
    }
    if (ids.isNotEmpty) {
      await _refreshLocal();
      notifyListeners();
    }
    return ids.length;
  }

  Future<void> _clearEmbeddingPendingMarker(String itemId) async {
    final current = await _repository.getById(itemId);
    if (current == null) return;
    await _repository.update(
      current.copyWith(
        metadata: _mergeMetadata(current, const {'embeddingPending': false}),
      ),
    );
    await _refreshLocal();
    notifyListeners();
  }

  Future<void> _clearPendingMarker(String itemId) async {
    final current = await _repository.getById(itemId);
    if (current == null) return;
    await _repository.update(
      current.copyWith(
        metadata: _mergeMetadata(current, const {
          'enrichmentPending': false,
          'enrichmentErrorDetail': '',
        }),
      ),
    );
    await _refreshLocal();
    notifyListeners();
  }

  bool get isSignedIn => _auth.isSignedIn;
  String? get signedInEmail => _auth.email;
  Object? get lastSyncError => _repository.lastError;

  /// Shared content waiting to be confirmed on the capture screen.
  SharePayload? get pendingShare => _pendingShare;

  /// Attaches the OS share bridge, reads any cold-start payload, and keeps
  /// listening for shares delivered while the app is running.
  Future<void> attachShareBridge(ShareBridge bridge) async {
    _shareBridge = bridge;
    bridge.attach();
    _shareSub = bridge.onShare.listen(_handleSharedPayload);
    final initial = await bridge.initialPayload();
    if (initial != null) _handleSharedPayload(initial);
  }

  /// Returns the pending shared payload and clears it (used by the capture
  /// screen to prefill the form once).
  SharePayload? consumePendingShare() {
    final pending = _pendingShare;
    _pendingShare = null;
    return pending;
  }

  void _handleSharedPayload(SharePayload payload) {
    _pendingShare = payload;
    notifyListeners();
  }

  static SupabaseItemsApi? _defaultRemote() {
    final client = SupabaseClientHolder.client;
    return client == null ? null : SupabaseItemsApi(client);
  }

  /// Restores the last selected library sort order and filters. Safe to call
  /// before [load]; malformed or unavailable preferences leave defaults.
  Future<void> hydrateViewPreferences() async {
    final preferences = _viewPreferences;
    if (preferences == null) return;

    final state = await preferences.load();
    if (state == null || _disposed) return;

    _sortOrder = SortOrder.values.firstWhere(
      (order) => order.name == state.sortOrder,
      orElse: () => SortOrder.newest,
    );
    _activeTag = state.tag;
    _activeCollection = state.collection;
    _activeCategory = state.category;
    _activeSource = state.source;
    for (final status in ItemStatusFilter.values) {
      if (status.name == state.status) {
        _activeStatus = status;
        break;
      }
    }
    resetPaging();
    notifyListeners();
  }

  LibraryViewState _currentViewState() => LibraryViewState(
    sortOrder: _sortOrder.name,
    tag: _activeTag,
    collection: _activeCollection,
    category: _activeCategory,
    source: _activeSource,
    status: _activeStatus?.name,
  );

  void _persistViewPreferences() {
    final preferences = _viewPreferences;
    if (preferences == null) return;
    unawaited(preferences.save(_currentViewState()));
  }

  Future<void> load() async {
    _loading = true;
    notifyListeners();
    _items = await _repository.fetchAll();
    // After sign-in, push local-only items created before login to the remote.
    // Revision / highlight / attachment reconciliation already runs inside
    // [ItemRepository.fetchAll]; the extra revision sync below only backfills
    // history for the items that were just reassigned to this user.
    final uid = _auth.userId;
    if (isSignedIn && uid != null) {
      final pushed = await _repository.pushLocalToRemote(uid);
      if (pushed > 0) {
        _items = await _repository.fetchAll();
        await _repository.syncRevisions();
      }
    }
    // Reconcile enrichment left pending by a previous process shutdown: any
    // item still flagged pending is requeued. Failed items stay failed until
    // explicitly retried via [retryFailedEnrichment].
    for (final item in _items) {
      if (item.enrichmentPending) {
        unawaited(_enqueueEnrichment(item.id));
      } else if (item.embeddingPending) {
        // Enrichment already settled; requeue only the vectorization job that
        // was still in flight when the previous process shut down.
        unawaited(_enqueueEmbedding(item.id));
      }
    }
    _semanticMatches.clear();
    _ftsResults = [];
    resetPaging();
    // Keep the disclosed count within the reloaded library after deletions
    // narrowed the list below the previously disclosed page.
    if (_visibleCount > _items.length) _visibleCount = _items.length;
    _loading = false;
    _subscribeRemote();
    notifyListeners();
    if (_query.trim().isNotEmpty) {
      _scheduleSemanticSearch();
      _scheduleFtsSearch();
    }
  }

  void setQuery(String value) {
    _query = value;
    resetPaging();
    notifyListeners();
    _scheduleSemanticSearch();
    _scheduleFtsSearch();
  }

  /// Debounced local FTS5 search: the index runs offline and ranks hits;
  /// in-memory keyword results stay visible meanwhile.
  void _scheduleFtsSearch() {
    _ftsDebounce?.cancel();
    _ftsDebounce = Timer(const Duration(milliseconds: 250), _runFtsSearch);
  }

  Future<void> _runFtsSearch() async {
    final q = _query.trim();
    if (q.isEmpty) {
      if (_ftsResults.isNotEmpty) {
        _ftsResults = [];
        notifyListeners();
      }
      return;
    }
    final token = ++_ftsToken;
    final results = await _repository.searchLocal(q);
    if (token != _ftsToken) return; // a newer query superseded this one
    _ftsResults = results;
    notifyListeners();
  }

  /// Debounced semantic search: embed the query and call `match_items` once
  /// the user stops typing. Keyword results stay visible meanwhile.
  void _scheduleSemanticSearch() {
    _searchDebounce?.cancel();
    _searchDebounce = Timer(
      const Duration(milliseconds: 350),
      _runSemanticSearch,
    );
  }

  Future<void> _runSemanticSearch() async {
    final q = _query.trim();
    if (q.isEmpty || !isSignedIn) {
      if (_semanticMatches.isNotEmpty) {
        _semanticMatches.clear();
        notifyListeners();
      }
      return;
    }
    final token = ++_searchToken;
    final vector = await embedder.embed(q);
    if (token != _searchToken) return; // a newer query superseded this one
    if (vector.isEmpty) {
      if (_semanticMatches.isNotEmpty) {
        _semanticMatches.clear();
        notifyListeners();
      }
      return;
    }
    final matches = await _repository.semanticSearch(queryEmbedding: vector);
    if (token != _searchToken) return;
    _semanticMatches
      ..clear()
      ..addEntries(matches.map((m) => MapEntry(m.itemId, m.similarity)));
    notifyListeners();
  }

  /// Fetches [rawUrl] and parses its HTML into a classified outcome.
  ///
  /// Unlike [previewLink], the outcome keeps a [PreviewFailureReason] for the
  /// stage that stopped the attempt, and retains recovered metadata on a
  /// metadata-only (login-walled / client-rendered) page. All classification
  /// uses local signals only; no network status or remote row is asserted.
  Future<PreviewOutcome> previewLinkOutcome(String rawUrl) async {
    final url = UrlNormalizer.validateUrl(rawUrl);
    if (url == null) {
      return const PreviewOutcome(reason: PreviewFailureReason.invalidUrl);
    }
    final fetcher = _fetcher;
    if (fetcher == null) {
      return const PreviewOutcome(reason: PreviewFailureReason.unreachable);
    }
    final page = await fetcher.fetch(url);
    if (page == null) {
      return const PreviewOutcome(reason: PreviewFailureReason.unreachable);
    }
    if (page.html.trim().isEmpty) {
      return const PreviewOutcome(reason: PreviewFailureReason.emptyBody);
    }
    final meta = LinkMetadata.parseHtml(page.html, baseUrl: page.finalUrl);
    if (!meta.hasContent) {
      return PreviewOutcome(
        metadata: meta,
        reason: PreviewFailureReason.metadataOnly,
      );
    }
    return PreviewOutcome(metadata: meta);
  }

  /// Fetches [rawUrl] and parses its HTML into metadata. Returns null when
  /// the URL is invalid, no fetcher was injected, or the page could not be
  /// fetched; callers fall back to a manual / URL-only clip in that case.
  Future<LinkMetadata?> previewLink(String rawUrl) async =>
      (await previewLinkOutcome(rawUrl)).metadata;

  Future<ClipItem> capture({
    required String url,
    String? title,
    String? content,
    String? siteName,
    String? author,
    String? publishedAt,
    String? siteFavicon,
    String? platform,
    int? wordCount,
    int? readingMinutes,
    bool localOnly = false,
  }) async {
    final now = DateTime.now().toUtc();
    final canonical = UrlNormalizer.canonicalize(url);
    // Local-first: persist the raw item immediately so it appears in the list
    // without waiting on the organizer or embedding. AI enrichment and the
    // vector run in a detached background queue; failures surface as a
    // pending-cleanup marker on the card instead of a missing excerpt.
    final metadata = <String, dynamic>{
      'enrichmentPending': true,
      if (localOnly) 'localOnly': true,
      if (platform != null && platform.isNotEmpty) 'sourcePlatform': platform,
    };
    final item = ClipItem(
      id: _uuid.v4(),
      userId: _auth.userId ?? 'local-user',
      canonicalUrl: canonical,
      url: url,
      title: (title == null || title.isEmpty) ? canonical : title,
      content: content,
      contentHash: content == null ? null : UrlNormalizer.contentHash(content),
      siteName: siteName,
      author: author,
      publishedAt: DateTime.tryParse(publishedAt ?? ''),
      siteFavicon: siteFavicon,
      wordCount: wordCount,
      readingMinutes: readingMinutes,
      metadata: metadata,
      clippedAt: now,
      createdAt: now,
      updatedAt: now,
    );
    await _repository.add(item);
    await _refreshLocal();
    notifyListeners();

    unawaited(_enqueueEnrichment(item.id));
    return item;
  }

  /// Reads an item, updates its title and/or excerpt through the repository,
  /// and refreshes the local list. Used by the detail screen for inline edits.
  Future<void> updateItemMeta(
    String id, {
    String? title,
    String? excerpt,
  }) async {
    final current = await _repository.getById(id);
    if (current == null) return;
    final updated = current.copyWith(
      title: title ?? current.title,
      excerpt: excerpt ?? current.excerpt,
    );
    await _repository.update(updated);
    await _refreshLocal();
    notifyListeners();
  }

  /// Reads the local cache into [_items] without a remote round-trip.
  Future<void> _refreshLocal() async {
    _items = await _repository.fetchLocal();
    _semanticMatches.clear();
    _ftsResults = [];
  }

  /// Submits the organize + embedding pipeline to the bounded background
  /// queue. Final failures are recorded on the item's metadata; the item
  /// stays in the library.
  Future<void> _enqueueEnrichment(String itemId) {
    return _enrichQueue
        .submit(itemId, () => _enrichInBackground(itemId))
        .catchError((Object error) async {
          final current = await _repository.getById(itemId);
          if (current == null || current.isDeleted) return;
          // A cancelled job only clears the pending marker; it is not a
          // terminal enrichment failure. A terminal failure records a short
          // trimmed reason on the item so the detail survives a reload.
          final patch = error is TaskCancelledException
              ? const {'enrichmentPending': false, 'enrichmentErrorDetail': ''}
              : {
                  'enrichmentPending': false,
                  'enrichmentError': true,
                  'enrichmentErrorDetail': _failureDetail(error),
                };
          await _repository.update(
            current.copyWith(metadata: _mergeMetadata(current, patch)),
          );
        })
        .whenComplete(() async {
          await _refreshLocal();
          notifyListeners();
        });
  }

  /// Re-enqueues enrichment for items whose previous background run exhausted
  /// the queue's retry budget. Clears the failure marker, restores pending
  /// state and submits each item to the background queue again. Returns the
  /// number of items retried.
  Future<int> retryFailedEnrichment() async {
    final failed = _items.where((e) => e.enrichmentFailed).toList();
    for (final item in failed) {
      final updated = item.copyWith(
        metadata: _mergeMetadata(item, const {
          'enrichmentPending': true,
          'enrichmentError': false,
          'enrichmentErrorDetail': '',
        }),
      );
      await _repository.update(updated);
      unawaited(_enqueueEnrichment(item.id));
    }
    if (failed.isNotEmpty) {
      await _refreshLocal();
      notifyListeners();
    }
    return failed.length;
  }

  /// Retries one persisted AI enrichment failure from the detail reader.
  /// Returns false when the item is missing or has no terminal enrichment
  /// failure. The retry is queued after the pending marker is persisted.
  Future<bool> retryEnrichmentForItem(String itemId) async {
    final current = await _repository.getById(itemId);
    if (current == null || !current.enrichmentFailed) return false;

    await _repository.update(
      current.copyWith(
        metadata: _mergeMetadata(current, const {
          'enrichmentPending': true,
          'enrichmentError': false,
          'enrichmentErrorDetail': '',
        }),
      ),
    );
    await _refreshLocal();
    notifyListeners();
    unawaited(_enqueueEnrichment(itemId));
    return true;
  }

  /// Re-enqueues items whose previous vectorization run exhausted the embedding
  /// queue's retry budget. Clears the persisted embedding error detail and
  /// submits each item to the standalone embedding queue again. Returns the
  /// number of items retried. The AI enrichment failure marker is left
  /// untouched: a vector outage never fails organization.
  Future<int> retryFailedEmbedding() async {
    final failed = _items
        .where((e) => e.embeddingErrorDetail.isNotEmpty)
        .toList();
    for (final item in failed) {
      final updated = item.copyWith(
        metadata: _mergeMetadata(item, const {
          'embeddingPending': true,
          'embeddingErrorDetail': '',
        }),
      );
      await _repository.update(updated);
      unawaited(_enqueueEmbedding(item.id));
    }
    if (failed.isNotEmpty) {
      await _refreshLocal();
      notifyListeners();
    }
    return failed.length;
  }

  /// Retries one persisted vectorization failure from the detail reader.
  /// Returns false when the item is missing or has no embedding error. AI
  /// organization state is intentionally untouched.
  Future<bool> retryEmbeddingForItem(String itemId) async {
    final current = await _repository.getById(itemId);
    if (current == null || current.embeddingErrorDetail.isEmpty) return false;

    await _repository.update(
      current.copyWith(
        metadata: _mergeMetadata(current, const {
          'embeddingPending': true,
          'embeddingErrorDetail': '',
        }),
      ),
    );
    await _refreshLocal();
    notifyListeners();
    unawaited(_enqueueEmbedding(itemId));
    return true;
  }

  /// Background enrichment: organize summary/tags, persist the item, then
  /// produce the embedding vector. Errors propagate to the queue, which
  /// retries within its bounded budget before reporting final failure.
  Future<void> _enrichInBackground(String itemId) async {
    final item = await _repository.getById(itemId);
    if (item == null || item.isDeleted) return;
    try {
      final aiResult = await ai.organize(
        title: item.title,
        content: item.content ?? '',
        siteName: item.siteName ?? '',
      );
      final current = await _repository.getById(itemId);
      if (current == null || current.isDeleted) return;
      final aiTags = normalizeCollectionNames(aiResult.tags);
      final next = current.copyWith(
        excerpt: aiResult.summary.isEmpty ? current.excerpt : aiResult.summary,
        categoryPath: aiResult.categoryPath,
        // Offline / local placeholder providers may return an empty tag list;
        // keep the existing tags instead of wiping manually assigned ones.
        tagIds: aiTags.isEmpty ? current.tagIds : aiTags,
        metadata: _mergeMetadata(current, const {'enrichmentPending': false}),
      );
      await _repository.update(next);

      // Vectorization runs on a dedicated queue, isolated from the AI organize
      // step: an embedder or embedding-persistence failure must not discard the
      // persisted summary and tags, nor mark the item as enrichment-failed. The
      // embedding queue retries within its own budget and retains the job for an
      // explicit later retry via [retryFailedEmbedding].
      unawaited(_enqueueEmbedding(next.id));
    } catch (error) {
      // Deletion can race an in-flight provider call. The item is no longer
      // visible, so don't retain a terminal queue failure or write metadata.
      final latest = await _repository.getById(itemId);
      if (latest == null || latest.isDeleted) return;
      rethrow;
    }
  }

  /// Submits a standalone vectorization job for [itemId] to the dedicated
  /// embedding queue. An embedding failure never flips the AI enrichment
  /// marker; only the embedding-only detail is persisted for retry.
  Future<void> _enqueueEmbedding(String itemId) async {
    // Drop any retained failure record synchronously so the requeued job no
    // longer appears in the failed list before the repository update below.
    _embeddingQueue.clearFailed(itemId);
    // Persist the pending marker before submitting so a process shutdown
    // leaves a recoverable record for the next load. A row deleted while the
    // job was queued must not be resurrected or enqueued.
    final current = await _repository.getById(itemId);
    if (current == null || current.isDeleted) return;
    await _repository.update(
      current.copyWith(
        metadata: _mergeMetadata(current, const {'embeddingPending': true}),
      ),
    );
    return _embeddingQueue
        .submit(itemId, () => _runEmbedding(itemId))
        .catchError((Object error) async {
          // A cancelled job only clears the pending marker; it is not a
          // terminal vectorization failure.
          if (error is TaskCancelledException) {
            await _clearEmbeddingPendingMarker(itemId);
            return;
          }
          final current = await _repository.getById(itemId);
          if (current == null || current.isDeleted) return;
          await _repository.update(
            current.copyWith(
              metadata: _mergeMetadata(current, {
                'embeddingPending': false,
                'embeddingErrorDetail': _failureDetail(error),
              }),
            ),
          );
        })
        .whenComplete(() async {
          await _refreshLocal();
          notifyListeners();
        });
  }

  /// Vectorize the item and persist the vector. On success any prior embedding
  /// error detail is cleared; failures are recorded per attempt and rethrown
  /// so the queue applies its bounded retry budget and backoff before retaining
  /// the job for an explicit later retry.
  Future<void> _runEmbedding(String itemId) async {
    final item = await _repository.getById(itemId);
    if (item == null || item.isDeleted) return;
    try {
      final vector = await embedder.embed(_embeddingText(item));
      final current = await _repository.getById(itemId);
      if (current == null || current.isDeleted) return;
      if (vector.isNotEmpty && vector.length == Env.cloudEmbeddingDims) {
        await _repository.upsertEmbedding(
          itemId: item.id,
          vector: vector,
          model: Env.cloudEmbeddingModel,
          dims: Env.cloudEmbeddingDims,
        );
      }
      await _repository.update(
        current.copyWith(
          metadata: _mergeMetadata(current, const {
            'embeddingPending': false,
            'embeddingErrorDetail': '',
          }),
        ),
      );
    } catch (error) {
      final current = await _repository.getById(itemId);
      if (current == null || current.isDeleted) return;
      await _repository.update(
        current.copyWith(
          metadata: _mergeMetadata(current, {
            'embeddingErrorDetail': _failureDetail(error),
          }),
        ),
      );
      rethrow;
    }
  }

  /// Compact embedding input: title + excerpt + leading body, capped so the
  /// embedding call stays cheap on long articles.
  String _embeddingText(ClipItem item) {
    final body = (item.content ?? '').trim();
    const maxBody = 1200;
    final truncated = body.length > maxBody ? body.substring(0, maxBody) : body;
    return [
      item.title,
      item.excerpt ?? '',
      truncated,
    ].where((e) => e.trim().isNotEmpty).join('\n');
  }

  /// Maximum length retained for a persisted enrichment failure detail.
  static const _maxErrorDetailLength = 200;

  /// Trims and caps a thrown error into a short persisted failure reason.
  String _failureDetail(Object error) {
    final message = error.toString().trim();
    if (message.isEmpty) return '';
    return message.length <= _maxErrorDetailLength
        ? message
        : message.substring(0, _maxErrorDetailLength).trim();
  }

  /// Merges an enrichment status patch without dropping unrelated metadata
  /// such as the local-only marker or capture source platform.
  Map<String, dynamic> _mergeMetadata(
    ClipItem item,
    Map<String, dynamic> patch,
  ) => {...item.metadata, ...patch};

  Future<ClipItem?> getById(String id) => _repository.getById(id);

  /// Version history of an item, newest first.
  Future<List<ItemRevision>> listRevisions(String itemId) =>
      _repository.listRevisions(itemId);

  /// Restores a past revision and reloads the library.
  Future<ClipItem?> restoreRevision(String itemId, String revisionId) async {
    final restored = await _repository.restoreRevision(itemId, revisionId);
    if (restored != null) await load();
    return restored;
  }

  /// True when the item was captured as local-only and must never be pushed
  /// to the remote by `pushLocalToRemote`.
  static bool isLocalOnly(ClipItem item) => item.metadata['localOnly'] == true;

  Future<void> delete(String id) async {
    // Pending jobs can be cancelled immediately; retained failures belong to
    // the deleted item and must not linger in the queue panel. Active jobs
    // detect the soft-deleted row after their provider call settles and stop.
    _enrichQueue.cancel(id);
    _embeddingQueue.cancel(id);
    _enrichQueue.clearFailed(id);
    _embeddingQueue.clearFailed(id);
    await _repository.softDelete(id);
    await load();
  }

  /// Bulk-import parsed text (bookmark HTML, CSV or URL list). Duplicate
  /// canonical URLs — already in the library or repeated within the batch —
  /// are skipped. Imported items are written through the repository (local
  /// cache + best-effort remote upsert) but do not trigger AI embedding.
  Future<ImportResult> importFromText(
    String text, {
    String? fileName,
    String? sourcePath,
  }) async {
    final parsed = bookmarkImporter.parse(
      text,
      fileName: fileName,
      sourcePath: sourcePath,
      userId: _auth.userId ?? 'local-user',
    );
    final seen = _existingCanonicals();
    final (added, skipped, failedItems) = await _addParsed(
      parsed,
      seen,
      fileName ?? '',
    );
    if (added > 0) {
      await load();
      await _resolveImportedWikilinks();
    }
    return ImportResult(
      parsed: parsed.length,
      added: added,
      skippedDuplicates: skipped,
      failedItems: failedItems,
    );
  }

  /// Read a picked file and import it.
  Future<ImportResult> importFromFile(String path) async {
    final text = await File(path).readAsString();
    return importFromText(
      text,
      fileName: _baseName(path),
      sourcePath: path,
    );
  }

  /// Import several picked files in one batch.
  ///
  /// Files are processed sequentially; canonical URLs already in the library
  /// or added by an earlier file in the same batch are skipped, so duplicates
  /// across files are deduplicated globally. [onProgress] fires before each
  /// file and after the last one; [shouldCancel] is checked between files and
  /// stops the batch at the next file boundary. A file that fails to read or
  /// parse is recorded in [BatchImportResult.files] with its error and does
  /// not abort the remaining files.
  Future<BatchImportResult> importFromFiles(
    List<String> paths, {
    BatchImportProgress? onProgress,
    bool Function()? shouldCancel,
  }) async {
    final expandedPaths = ImportFileDiscovery.expandPaths(paths);
    final seen = _existingCanonicals();
    final results = <BatchFileResult>[];
    var cancelled = false;
    var totalParsed = 0;
    var totalAdded = 0;
    var totalSkipped = 0;
    var totalFailedItems = 0;
    var failedFiles = 0;

    // Shared with the import queue's pump so a cancel requested while one large
    // file is being written stops the remaining rows promptly instead of
    // waiting for the next file boundary. Cleared in [finally].
    _importQueue.shouldCancel = shouldCancel;
    try {
      for (var i = 0; i < expandedPaths.length; i++) {
        final path = expandedPaths[i];
        final fileName = _baseName(path);
        onProgress?.call(i, expandedPaths.length, fileName);
        if (shouldCancel?.call() ?? false) {
          cancelled = true;
          break;
        }
        try {
          final text = await File(path).readAsString();
          final parsed = bookmarkImporter.parse(
            text,
            fileName: fileName,
            sourcePath: path,
            userId: _auth.userId ?? 'local-user',
          );
          final (added, skipped, failedItems) = await _addParsed(
            parsed,
            seen,
            fileName,
          );
          totalParsed += parsed.length;
          totalAdded += added;
          totalSkipped += skipped;
          totalFailedItems += failedItems;
          results.add(
            BatchFileResult(
              fileName: fileName,
              parsed: parsed.length,
              added: added,
              skippedDuplicates: skipped,
              failedItems: failedItems,
            ),
          );
        } catch (e) {
          failedFiles++;
          results.add(
            BatchFileResult(
              fileName: fileName,
              parsed: 0,
              added: 0,
              skippedDuplicates: 0,
              failedItems: 0,
              error: '$e',
            ),
          );
        }
        // The queue pump has already cancelled remaining rows of this file once
        // the current write settles; stop processing further files as well.
        if (shouldCancel?.call() ?? false) {
          cancelled = true;
          break;
        }
      }
    } finally {
      _importQueue.shouldCancel = null;
    }

    onProgress?.call(expandedPaths.length, expandedPaths.length, '');
    if (totalAdded > 0) {
      await load();
      await _resolveImportedWikilinks();
    }
    return BatchImportResult(
      files: results,
      totalParsed: totalParsed,
      totalAdded: totalAdded,
      totalSkipped: totalSkipped,
      failedFiles: failedFiles,
      cancelled: cancelled,
      totalFailedItems: totalFailedItems,
    );
  }

  Set<String> _existingCanonicals() =>
      _items.map((e) => e.canonicalUrl).toSet();

  /// Add parsed items whose canonical URL is not already in [seen].
  /// [seen] is mutated so later calls in the same batch skip repeats. Each
  /// record runs through [_importQueue]; a failing repository write is retained
  /// as a per-item failure and does not abort the remaining records.
  Future<(int added, int skipped, int failedItems)> _addParsed(
    List<ClipItem> parsed,
    Set<String> seen,
    String sourceFile,
  ) async {
    var skipped = 0;
    final entries = <ImportEntry>[];
    for (var i = 0; i < parsed.length; i++) {
      final item = parsed[i];
      if (!seen.add(item.canonicalUrl)) {
        skipped++;
        continue;
      }
      final (entry, outcome) = await _importQueue.submit(
        canonicalUrl: item.canonicalUrl,
        title: item.title,
        sourceFile: sourceFile,
        sourceIndex: i,
        sourceFields: ImportEntry.sourceFieldsFromMetadata(item.metadata),
        metadata: item.metadata,
        task: (entry) async {
          final saved = item.copyWith(
            metadata: {...item.metadata, ...entry.toItemMetadata()},
          );
          await _repository.add(saved);
          await _importMarkdownAttachments(saved);
        },
      );
      // Only records that actually ran in this import call — new entries or
      // retained failures retried via resubmission — contribute to the
      // per-file result. A queue-level duplicate was not executed here.
      if (outcome != ImportSubmitOutcome.duplicate) entries.add(entry);
    }
    await _importQueue.drain();
    var added = 0;
    var failedItems = 0;
    for (final entry in entries) {
      switch (entry.status) {
        case ImportEntryStatus.succeeded:
          added++;
        case ImportEntryStatus.failed:
          failedItems++;
        default:
          break;
      }
    }
    return (added, skipped, failedItems);
  }

  /// Copies local files referenced by an imported Markdown note into
  /// app-managed storage and creates attachment metadata rows. Missing or
  /// unreadable attachments are best-effort: the note itself was already
  /// imported and the original reference remains in item metadata.
  Future<void> _importMarkdownAttachments(ClipItem item) async {
    final references = item.metadata['attachmentReferences'];
    if (references is! List || references.isEmpty) return;

    List<Attachment> existing;
    try {
      existing = await _repository.listAttachments(item.id);
    } catch (_) {
      return;
    }
    final existingIds = existing.map((attachment) => attachment.id).toSet();

    for (final raw in references) {
      if (raw is! Map) continue;
      final resolvedPath = raw['resolvedPath']?.toString();
      if (resolvedPath == null || resolvedPath.isEmpty) continue;

      final source = File(resolvedPath);
      if (!await source.exists()) continue;

      final attachmentId =
          _stableImportAttachmentId(item.id, resolvedPath);
      if (existingIds.contains(attachmentId)) continue;

      final fileName = _baseName(resolvedPath);
      try {
        final copied = await _attachmentStore.copy(
          sourcePath: resolvedPath,
          itemId: item.id,
          attachmentId: attachmentId,
          fileName: fileName,
        );
        final bytes = await File(copied.path).readAsBytes();
        await _repository.addAttachment(
          attachmentId: attachmentId,
          itemId: item.id,
          fileName: fileName,
          bytes: bytes,
          mimeType: raw['mimeType']?.toString() ??
              AttachmentPaths.mimeFromExtension(fileName),
          sizeBytes: copied.sizeBytes,
          userId: _auth.userId ?? 'local-user',
          localFilePath: copied.path,
        );
        existingIds.add(attachmentId);
      } catch (_) {
        // Attachment copying must not fail an otherwise successful note
        // import. The reference list remains available for a later retry.
      }
    }
  }

  String _stableImportAttachmentId(String itemId, String sourcePath) {
    return _uuid.v5(
      // The current uuid package exposes the URL namespace as a deprecated
      // String constant; v5 still requires that String.
      // ignore: deprecated_member_use
      Uuid.NAMESPACE_URL,
      '$itemId\u0000$sourcePath',
    );
  }

  /// Backfills wikilink target associations after an import batch. This also
  /// resolves links from an earlier batch when their target note arrives later.
  Future<void> _resolveImportedWikilinks() async {
    final changes = _wikilinkResolver.resolveChanged(_items);
    if (changes.isEmpty) return;

    for (final entry in changes.entries) {
      ClipItem? current;
      for (final item in _items) {
        if (item.id == entry.key) {
          current = item;
          break;
        }
      }
      if (current == null) continue;

      await _repository.update(
        current.copyWith(
          metadata: {...current.metadata, 'wikilinks': entry.value},
        ),
      );
    }
    await load();
  }

  /// Retained per-item import failures for the failure list UI.
  List<ImportEntry> get importFailedEntries => _importQueue.failedEntries;

  /// Pending record count on the import queue.
  int get importPendingCount => _importQueue.pendingCount;

  /// Entries still waiting on the import queue, in FIFO order. Running entries
  /// cannot be interrupted; the UI exposes cancel only for this list.
  List<ImportEntry> get importPendingEntries => _importQueue.pendingEntries;

  /// Cancels a pending import record by its canonical URL. Returns false for
  /// a running or unknown entry; running entries finish to completion.
  bool cancelImportPending(String canonicalUrl) =>
      _importQueue.cancel(canonicalUrl);

  /// Running record count on the import queue.
  int get importRunningCount => _importQueue.runningCount;

  /// Retained failed record count on the import queue.
  int get importFailedCount => _importQueue.failedCount;

  /// Ids (canonical URLs) of retained failed import records, in queue order.
  List<String> get importFailedIds =>
      _importQueue.failedEntries.map((e) => e.id).toList();

  /// Readable retained error for a failed import record, or null.
  String? importFailureMessage(String canonicalUrl) =>
      _importQueue.failureMessageFor(canonicalUrl);

  /// Re-queues retained failed import records and waits for the queue to idle.
  /// Reloads the library when at least one record succeeds; returns the count
  /// requeued.
  Future<int> retryImportFailed() async {
    final retried = _importQueue.retryFailed();
    if (retried == 0) return 0;
    await _importQueue.drain();
    await load();
    return retried;
  }

  /// Drops a retained failed import record without requeuing it.
  void clearImportFailed(String canonicalUrl) =>
      _importQueue.clearFailed(canonicalUrl);

  /// Drops every retained failed import record without requeuing them.
  void clearAllImportFailed() => _importQueue.clearAllFailed();

  static String _baseName(String path) {
    final normalized = path.replaceAll('\\', '/');
    final i = normalized.lastIndexOf('/');
    return i >= 0 ? normalized.substring(i + 1) : normalized;
  }

  // ---------------------------------------------------------------------------
  // Auth
  // ---------------------------------------------------------------------------

  Future<void> signIn(String email, String password) async {
    await _auth.signInWithPassword(email: email, password: password);
    await load();
  }

  Future<void> signUp(String email, String password) async {
    await _auth.signUp(email: email, password: password);
    await load();
  }

  /// Starts a third-party OAuth sign-in (Google / GitHub). The session arrives
  /// via the auth state stream; [load] refreshes the library after launch.
  Future<void> signInWithOAuth(OAuthProvider provider) async {
    await _auth.signInWithOAuth(provider, redirectTo: buildOAuthRedirectUri());
    await load();
  }

  Future<void> signOut() async {
    await _auth.signOut();
    await load();
  }

  /// Distinct tags with occurrence counts, for the tags view. Per-item
  /// labels are trimmed and de-duplicated before counting; equal counts keep
  /// a stable A–Z name order.
  Map<String, int> get tagCounts =>
      _tagCountsCache ??= Map.unmodifiable(_computeTagCounts());

  Map<String, int> _computeTagCounts() {
    final counts = <String, int>{};
    for (final item in _items) {
      if (item.isDeleted) continue;
      for (final tag in normalizeCollectionNames(item.tagIds)) {
        counts[tag] = (counts[tag] ?? 0) + 1;
      }
    }
    return _orderedLabelCounts(counts);
  }

  /// Distinct source labels with occurrence counts, for the sidebar source
  /// filter. Keys are returned in label A–Z order so the filter pills stay
  /// stable across library reloads.
  Map<String, int> get sourceCounts =>
      _sourceCountsCache ??= Map.unmodifiable(_computeSourceCounts());

  Map<String, int> _computeSourceCounts() {
    final counts = <String, int>{};
    for (final item in _items) {
      if (item.isDeleted) continue;
      final label = sourceLabel(item);
      counts[label] = (counts[label] ?? 0) + 1;
    }
    final ordered = <String, int>{};
    for (final label in counts.keys.toList()..sort()) {
      ordered[label] = counts[label]!;
    }
    return ordered;
  }

  /// Distinct collection / category paths, for the collections view, sorted
  /// A–Z so the sidebar and page render in a stable order.
  List<String> get categoryPaths =>
      _categoryPathsCache ??= List.unmodifiable(_computeCategoryPaths());

  List<String> _computeCategoryPaths() {
    final paths = _items
        .where((e) => !e.isDeleted)
        .map((e) => e.categoryPath)
        .whereType<String>()
        .where((p) => p.isNotEmpty)
        .toSet()
        .toList();
    paths.sort();
    return paths;
  }

  /// User collections with occurrence counts, for the collections view.
  Map<String, int> get collectionCounts =>
      _collectionCountsCache ??= Map.unmodifiable(_computeCollectionCounts());

  Map<String, int> _computeCollectionCounts() {
    final counts = <String, int>{};
    for (final item in _items) {
      if (item.isDeleted) continue;
      for (final name in normalizeCollectionNames(item.collectionIds)) {
        counts[name] = (counts[name] ?? 0) + 1;
      }
    }
    return _orderedLabelCounts(counts);
  }

  /// Orders label counts by frequency descending, then label name ascending
  /// case-insensitively, so equal-count labels do not shuffle between loads.
  Map<String, int> _orderedLabelCounts(Map<String, int> counts) {
    final ordered = <String, int>{};
    final entries = counts.entries.toList()
      ..sort((a, b) {
        final byCount = b.value.compareTo(a.value);
        if (byCount != 0) return byCount;
        return a.key.toLowerCase().compareTo(b.key.toLowerCase());
      });
    for (final entry in entries) {
      ordered[entry.key] = entry.value;
    }
    return ordered;
  }

  /// Sorted distinct collection names, for the picker sheet.
  List<String> get collectionNames => collectionCounts.keys.toList()..sort();

  /// Normalizes collection names: trim, drop empties, dedupe preserving order.
  static List<String> normalizeCollectionNames(List<String> names) {
    final seen = <String>{};
    final out = <String>[];
    for (final raw in names) {
      final n = raw.trim();
      if (n.isEmpty || !seen.add(n)) continue;
      out.add(n);
    }
    return out;
  }

  /// Sets the collections attached to an item, persisting through the
  /// repository (which reconciles `item_collections` remotely when signed in).
  Future<void> setItemCollections(String itemId, List<String> names) async {
    final item = await _repository.getById(itemId);
    if (item == null) return;
    final normalized = normalizeCollectionNames(names);
    await _repository.update(item.copyWith(collectionIds: normalized));
    await load();
  }

  /// Adds a collection label to an item, keeping the existing links and
  /// de-duplicating against the current list case-insensitively. A blank
  /// label is ignored and an unknown item id is a no-op.
  Future<void> addCollectionToItem(String itemId, String name) async {
    final canonical = _canonicalLabel(name);
    if (canonical == null) return;
    final item = await _repository.getById(itemId);
    if (item == null) return;
    final merged = _mergeLabels(item.collectionIds, canonical);
    if (_sameLabels(item.collectionIds, merged)) return;
    await _repository.update(item.copyWith(collectionIds: merged));
    await load();
  }

  /// Removes a collection link from an item; other collections and the item
  /// itself are kept. A blank label or unknown item id is a no-op.
  Future<void> removeCollectionFromItem(String itemId, String name) async {
    final target = _canonicalLabel(name);
    if (target == null) return;
    final item = await _repository.getById(itemId);
    if (item == null) return;
    final next = normalizeCollectionNames(
      item.collectionIds.where((c) => !_sameLabel(c, target)).toList(),
    );
    if (_sameLabels(item.collectionIds, next)) return;
    await _repository.update(item.copyWith(collectionIds: next));
    await load();
  }

  /// Sets the tags attached to an item, persisting through the repository
  /// (tags are stored on the item row and synced remotely when signed in).
  Future<void> setItemTags(String itemId, List<String> tags) async {
    final item = await _repository.getById(itemId);
    if (item == null) return;
    final normalized = normalizeCollectionNames(tags);
    await _repository.update(item.copyWith(tagIds: normalized));
    await load();
  }

  /// Adds a tag to an item, keeping the existing links and de-duplicating
  /// against the current list case-insensitively. A blank label is ignored
  /// and an unknown item id is a no-op.
  Future<void> addTagToItem(String itemId, String tag) async {
    final canonical = _canonicalLabel(tag);
    if (canonical == null) return;
    final item = await _repository.getById(itemId);
    if (item == null) return;
    final merged = _mergeLabels(item.tagIds, canonical);
    if (_sameLabels(item.tagIds, merged)) return;
    await _repository.update(item.copyWith(tagIds: merged));
    await load();
  }

  /// Removes a tag link from an item; other tags and the item itself are
  /// kept. A blank label or unknown item id is a no-op.
  Future<void> removeTagFromItem(String itemId, String tag) async {
    final target = _canonicalLabel(tag);
    if (target == null) return;
    final item = await _repository.getById(itemId);
    if (item == null) return;
    final next = normalizeCollectionNames(
      item.tagIds.where((t) => !_sameLabel(t, target)).toList(),
    );
    if (_sameLabels(item.tagIds, next)) return;
    await _repository.update(item.copyWith(tagIds: next));
    await load();
  }

  /// Renames a collection label across every active item. Item links are
  /// reconciled so the old label disappears, merged duplicates are dropped,
  /// and the active collection filter follows the rename.
  Future<void> renameCollection(String oldName, String newName) async {
    final old = _normalizeFilter(oldName);
    final next = _normalizeFilter(newName);
    if (old == null || next == null || old == next) return;
    await _relabel(
      labelsOf: (item) => item.collectionIds,
      withLabels: (item, labels) => item.copyWith(collectionIds: labels),
      oldName: old,
      newName: next,
    );
    if (_activeCollection != null && _sameLabel(_activeCollection!, old)) {
      _activeCollection = next;
    }
    notifyListeners();
    await load();
  }

  /// Removes a collection label from every active item; the label no longer
  /// appears in counts and the active filter is cleared if it matched.
  Future<void> deleteCollection(String name) async {
    final target = _normalizeFilter(name);
    if (target == null) return;
    await _relabel(
      labelsOf: (item) => item.collectionIds,
      withLabels: (item, labels) => item.copyWith(collectionIds: labels),
      oldName: target,
      newName: null,
    );
    if (_activeCollection != null && _sameLabel(_activeCollection!, target)) {
      _activeCollection = null;
    }
    notifyListeners();
    await load();
  }

  /// Renames a tag label across every active item, mirroring
  /// [renameCollection] for tag links.
  Future<void> renameTag(String oldTag, String newTag) async {
    final old = _normalizeFilter(oldTag);
    final next = _normalizeFilter(newTag);
    if (old == null || next == null || old == next) return;
    await _relabel(
      labelsOf: (item) => item.tagIds,
      withLabels: (item, labels) => item.copyWith(tagIds: labels),
      oldName: old,
      newName: next,
    );
    if (_activeTag != null && _sameLabel(_activeTag!, old)) {
      _activeTag = next;
    }
    notifyListeners();
    await load();
  }

  /// Removes a tag label from every active item; clears the active tag filter
  /// when it matched the deleted label.
  Future<void> deleteTag(String tag) async {
    final target = _normalizeFilter(tag);
    if (target == null) return;
    await _relabel(
      labelsOf: (item) => item.tagIds,
      withLabels: (item, labels) => item.copyWith(tagIds: labels),
      oldName: target,
      newName: null,
    );
    if (_activeTag != null && _sameLabel(_activeTag!, target)) {
      _activeTag = null;
    }
    notifyListeners();
    await load();
  }

  /// Shared bulk relabel: walks active items, swaps [oldName] for [newName]
  /// (or drops it when [newName] is null), normalizes/dedupes the remaining
  /// labels, and persists only rows whose label list changed. Matching and
  /// dedupe are case/whitespace-insensitive, matching the filter, add and
  /// merge paths, so a stored spelling such as "Work" is still relabeled when
  /// the operation arrives as "work".
  Future<void> _relabel({
    required List<String> Function(ClipItem item) labelsOf,
    required ClipItem Function(ClipItem item, List<String> labels) withLabels,
    required String oldName,
    required String? newName,
  }) async {
    for (final item in List<ClipItem>.from(_items)) {
      if (item.isDeleted) continue;
      final labels = labelsOf(item);
      if (!_hasLabel(labels, oldName)) continue;
      final nextLabels = <String>[];
      for (final label in labels) {
        if (_sameLabel(label, oldName)) {
          if (newName != null) {
            // Fold the replacement in through the same case-insensitive
            // merge used by add flows, so a collision with an existing
            // spelling (e.g. "Work" vs "work") leaves one label.
            _appendLabelCaseInsensitive(nextLabels, newName);
          }
          // Deletion: the matched label is dropped entirely.
        } else {
          _appendLabelCaseInsensitive(nextLabels, label);
        }
      }
      if (_sameLabels(labels, nextLabels)) continue;
      await _repository.update(withLabels(item, nextLabels));
    }
  }

  /// Appends [label] unless an existing entry matches case-insensitively
  /// after trimming; the first stored spelling and order are preserved.
  void _appendLabelCaseInsensitive(List<String> labels, String label) {
    final canonical = _canonicalLabel(label);
    if (canonical == null || _hasLabel(labels, canonical)) return;
    labels.add(canonical);
  }

  static bool _sameLabels(List<String> a, List<String> b) =>
      a.length == b.length && a.every((e) => b.contains(e));

  /// Trims a label and returns null for blank input; shared by tag and
  /// collection create / remove flows.
  static String? _canonicalLabel(String? name) {
    final n = name?.trim();
    return (n == null || n.isEmpty) ? null : n;
  }

  /// Adds [incoming] to [existing], treating labels equal case-insensitively
  /// as duplicates; the first stored spelling and existing order are kept.
  static List<String> _mergeLabels(List<String> existing, String incoming) {
    final lower = existing.map((e) => e.toLowerCase()).toSet();
    final base = lower.contains(incoming.toLowerCase())
        ? existing
        : [...existing, incoming];
    return normalizeCollectionNames(base);
  }

  /// Case-insensitive label equality after trimming.
  static bool _sameLabel(String a, String b) =>
      a.trim().toLowerCase() == b.trim().toLowerCase();

  /// Membership check matching the same case-insensitive, trimmed equality
  /// used by tag / collection merge and rename flows, so a filter label
  /// matches a stored spelling that differs only in casing or spacing.
  static bool _hasLabel(List<String> labels, String target) =>
      labels.any((label) => _sameLabel(label, target));

  /// Active highlights for an item, newest first.
  Future<List<Highlight>> listHighlights(String itemId) =>
      _repository.listHighlights(itemId);

  /// Adds a highlight to an item and pushes it to the remote best-effort.
  Future<Highlight> addHighlight({
    required String itemId,
    required String quote,
    String? context,
    String? color,
    int? occurrence,
  }) async {
    final h = await _repository.addHighlight(
      itemId: itemId,
      quote: quote,
      context: context,
      color: color,
      occurrence: occurrence,
      userId: _auth.userId ?? 'local-user',
    );
    return h;
  }

  /// Deletes a highlight locally and soft-deletes it on the remote.
  Future<void> deleteHighlight(String id) => _repository.deleteHighlight(id);

  /// Active attachments for an item, newest first.
  Future<List<Attachment>> listAttachments(String itemId) =>
      _repository.listAttachments(itemId);

  /// Resolves a short-lived download URL for a cloud attachment. Local files
  /// are opened directly and metadata-only placeholders have no URL.
  Future<Uri?> resolveAttachmentDownloadUri(Attachment attachment) =>
      _repository.resolveAttachmentDownloadUri(attachment);

  /// Manually retries uploading a local attachment whose background upload
  /// failed. Automatic retries also run during attachment reconciliation.
  Future<AttachmentUploadResult> retryAttachmentUpload(
    Attachment attachment,
  ) =>
      _repository.uploadLocalAttachment(
        attachment,
        userId: _auth.userId,
      );

  /// Picks a file from the device, reads its bytes and attaches it to the
  /// item. Uploads to Storage when signed in; otherwise keeps a local-only row.
  /// Returns the created attachment, or null if the user cancelled.
  Future<Attachment?> pickAndAttach(String itemId) async {
    final files = await FilePicker.pickFiles(type: FileType.any);
    if (files.isEmpty) return null;
    final file = files.first;
    final path = file.path;
    if (path == null) return null;
    final bytes = await File(path).readAsBytes();
    return _repository.addAttachment(
      itemId: itemId,
      fileName: file.name,
      bytes: bytes,
      mimeType: AttachmentPaths.mimeFromExtension(file.name),
      sizeBytes: bytes.length,
      userId: _auth.userId ?? 'local-user',
    );
  }

  /// Deletes an attachment locally and soft-deletes it on the remote.
  Future<void> deleteAttachment(String id) => _repository.deleteAttachment(id);

  /// Coalesces a burst of realtime change events into a single targeted
  /// refresh: changed rows are patched into the local cache instead of a full
  /// library reload. A failed patch falls back to a full reconciliation.
  void handleRemoteChange() {
    if (_loading) return;
    _remoteReloadDebounce?.cancel();
    _remoteReloadDebounce = Timer(_remoteReloadDelay, _patchRemoteChanges);
  }

  Future<void> _patchRemoteChanges() async {
    // Offline / local-only mode: refresh from the local cache only.
    if (!isSignedIn || _repository.remote == null) {
      await _refreshLocal();
      notifyListeners();
      return;
    }
    try {
      final changed = await _repository.fetchChangedSinceLocalCursor();
      for (final item in changed) {
        final index = _items.indexWhere((e) => e.id == item.id);
        if (index >= 0) {
          _items[index] = item;
        } else if (!item.isDeleted) {
          _items.add(item);
        }
      }
      _items = _items.where((e) => !e.isDeleted).toList()
        ..sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
    } catch (_) {
      // Cursor expired or patch failed: full reconciliation on the next tick.
      await load();
      return;
    }
    notifyListeners();
  }

  void _subscribeRemote() {
    final client = SupabaseClientHolder.client;
    if (client == null || _changesChannel != null) return;
    final channel = client.channel('items-changes');
    channel
        .onPostgresChanges(
          event: PostgresChangeEvent.all,
          schema: 'public',
          table: 'items',
          callback: (_) => handleRemoteChange(),
        )
        .subscribe();
    _changesChannel = channel;
  }

  @override
  void notifyListeners() {
    // Detached background callbacks may settle after dispose; skip observer
    // notifications on a released store instead of notifying a disposed
    // ChangeNotifier.
    if (_disposed) return;
    // Drop the filtered snapshot so the next getter rebuilds against the
    // latest items, query, filters, sort and search results.
    _filteredCache = null;
    _pagedCache = null;
    // Label/source/category aggregations are derived from the same items;
    // invalidate them together so counts never outlive a mutation.
    _tagCountsCache = null;
    _sourceCountsCache = null;
    _collectionCountsCache = null;
    _categoryPathsCache = null;
    super.notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _searchDebounce?.cancel();
    _ftsDebounce?.cancel();
    _remoteReloadDebounce?.cancel();
    _authSub?.cancel();
    _shareSub?.cancel();
    _shareBridge?.dispose();
    _changesChannel?.unsubscribe();
    // Release pending enrichment jobs so detached provider calls do not keep
    // running against a released store; active jobs finish on their own.
    _enrichQueue.cancelPending();
    _embeddingQueue.cancelPending();
    // Drop retained failure records (error objects and job closures) so the
    // queue does not keep them alive after the store has been disposed.
    _enrichQueue.clearAllFailed();
    _embeddingQueue.clearAllFailed();
    super.dispose();
  }
}
