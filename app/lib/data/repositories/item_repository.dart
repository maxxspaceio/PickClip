import '../local/local_store.dart';
import '../models/clip_item.dart';
import '../remote/remote_item_store.dart';
import '../remote/supabase_items_api.dart' show SemanticMatch;

/// Reads/writes clipped items. Local cache is the source of truth offline;
/// the remote Supabase table mirrors it once signed in. Every remote call is
/// best-effort: failures are recorded in [lastError] and the cache keeps
/// working without a network connection.
class ItemRepository {
  ItemRepository({LocalStore? local, RemoteItemStore? remote})
      : _local = local ?? LazyLocalStore(),
        _remote = remote;

  final LocalStore _local;
  final RemoteItemStore? _remote;

  /// Last remote failure, for diagnostics in the settings screen. Null when
  /// the last operation succeeded or no remote call was attempted.
  Object? lastError;

  Future<List<ClipItem>> fetchAll() async {
    if (_remote != null) {
      try {
        final remoteItems = await _remote.fetchItems();
        for (final item in remoteItems) {
          await _local.upsert(item);
        }
        lastError = null;
      } catch (e) {
        lastError = e;
      }
    }
    final cached = await _local.loadItems();
    cached.sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
    return cached;
  }

  Future<ClipItem?> getById(String id) async {
    final items = await _local.loadItems();
    final match = items.where((e) => e.id == id);
    return match.isEmpty ? null : match.first;
  }

  Future<void> add(ClipItem item) async {
    await _local.upsert(item);
    await _runRemote(() => _remote!.upsertItem(item));
  }

  Future<void> update(ClipItem item) async {
    await _local.upsert(item);
    await _runRemote(() => _remote!.upsertItem(item));
  }

  Future<void> softDelete(String id) async {
    final item = await getById(id);
    if (item == null) return;
    final tombstoned = item.copyWith(deletedAt: DateTime.now().toUtc());
    await _local.upsert(tombstoned);
    await _runRemote(() => _remote!.tombstone(id));
  }

  /// Best-effort write of an item's embedding to the remote `embeddings`
  /// table. Failures are recorded but never block clipping.
  Future<void> upsertEmbedding({
    required String itemId,
    required List<double> vector,
    required String model,
    required int dims,
  }) async {
    final remote = _remote;
    if (remote == null) return;
    await _runRemote(() => remote.upsertEmbedding(
          itemId: itemId,
          vector: vector,
          model: model,
          dims: dims,
        ));
  }

  /// Pushes local-only items (created before sign-in, whose [ClipItem.userId]
  /// differs from [userId]) to the remote after login. Each item is reassigned
  /// to [userId], upserted remotely, and the local cache is updated. Best-effort:
  /// a failure on one item is recorded in [lastError] and skipped; returns the
  /// number successfully pushed. Idempotent — already-synced items are skipped.
  Future<int> pushLocalToRemote(String userId) async {
    final remote = _remote;
    if (remote == null) return 0;
    final local = await _local.loadItems();
    final pending = local.where((e) => e.userId != userId).toList();
    var pushed = 0;
    var hadFailure = false;
    for (final item in pending) {
      try {
        final reassigned = item.copyWith(userId: userId);
        await remote.upsertItem(reassigned);
        await _local.upsert(reassigned);
        pushed++;
      } catch (e) {
        hadFailure = true;
        lastError = e;
      }
    }
    if (!hadFailure) lastError = null;
    return pushed;
  }

  /// Semantic search via the `match_items` RPC. Returns an empty list when
  /// offline, unsigned in, or the RPC fails; keyword search still works.
  Future<List<SemanticMatch>> semanticSearch({
    required List<double> queryEmbedding,
    int matchCount = 20,
    double minSimilarity = 0.35,
  }) async {
    final remote = _remote;
    if (remote == null) return const [];
    try {
      final matches = await remote.semanticSearch(
        queryEmbedding: queryEmbedding,
        matchCount: matchCount,
        minSimilarity: minSimilarity,
      );
      lastError = null;
      return matches;
    } catch (e) {
      lastError = e;
      return const [];
    }
  }

  Future<void> _runRemote(Future<void> Function() action) async {
    if (_remote == null) return;
    try {
      await action();
      lastError = null;
    } catch (e) {
      lastError = e;
    }
  }

  /// Merges keyword hits with semantic hits: keyword matches keep their
  /// order; semantic-only items are appended sorted by similarity descending.
  /// Duplicates and ids not present in the cache are dropped.
  static List<ClipItem> mergeSearchResults(
    List<ClipItem> keyword,
    List<SemanticMatch> semantic,
    List<ClipItem> cache,
  ) {
    final byId = {for (final e in cache) e.id: e};
    final seen = <String>{};
    final result = <ClipItem>[];
    for (final item in keyword) {
      if (seen.add(item.id)) result.add(item);
    }
    // Dedupe semantic hits by itemId, keeping the highest similarity.
    final best = <String, SemanticMatch>{};
    for (final m in semantic) {
      final existing = best[m.itemId];
      if (existing == null || m.similarity > existing.similarity) {
        best[m.itemId] = m;
      }
    }
    final semanticOnly = best.values
        .where((m) => !seen.contains(m.itemId) && byId.containsKey(m.itemId))
        .toList()
      ..sort((a, b) => b.similarity.compareTo(a.similarity));
    for (final m in semanticOnly) {
      result.add(byId[m.itemId]!);
      seen.add(m.itemId);
    }
    return result;
  }

  /// Client-side keyword search over cached items (title, excerpt, content,
  /// tags, category path).
  List<ClipItem> search(List<ClipItem> items, String query) {
    final q = query.trim().toLowerCase();
    if (q.isEmpty) return items;
    return items.where((e) {
      return e.title.toLowerCase().contains(q) ||
          (e.excerpt ?? '').toLowerCase().contains(q) ||
          (e.content ?? '').toLowerCase().contains(q) ||
          e.categoryPath?.toLowerCase().contains(q) == true ||
          e.tagIds.any((t) => t.toLowerCase().contains(q));
    }).toList();
  }
}
