import '../local/local_store.dart';
import '../models/clip_item.dart';
import '../remote/supabase_items_api.dart';

/// Reads/writes clipped items. Local cache is the source of truth offline;
/// the remote Supabase table mirrors it once signed in. Every remote call is
/// best-effort: failures are recorded in [lastError] and the cache keeps
/// working without a network connection.
class ItemRepository {
  ItemRepository({LocalStore? local, SupabaseItemsApi? remote})
      : _local = local ?? LocalStore.instance,
        _remote = remote;

  final LocalStore _local;
  final SupabaseItemsApi? _remote;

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

  Future<void> _runRemote(Future<void> Function() action) async {
    if (_remote == null) return;
    try {
      await action();
      lastError = null;
    } catch (e) {
      lastError = e;
    }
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
