import 'package:supabase_flutter/supabase_flutter.dart';
import '../local/local_store.dart';
import '../models/clip_item.dart';
import '../remote/supabase_client.dart';

/// Reads/writes clipped items. Local cache is the source of truth offline;
/// remote Supabase tables mirror it once signed in.
class ItemRepository {
  ItemRepository({LocalStore? local}) : _local = local ?? LocalStore.instance;

  final LocalStore _local;
  SupabaseClient? get _remote => SupabaseClientHolder.client;

  Future<List<ClipItem>> fetchAll() async {
    // Remote pull (MVP best-effort; RLS already scopes rows to current user).
    if (_remote != null) {
      try {
        final rows = await _remote!
            .from('items')
            .select()
            .isFilter('deleted_at', null)
            .order('updated_at', ascending: false);
        for (final row in rows) {
          final item = ClipItem.fromRow(row);
          await _local.upsert(item);
        }
      } catch (_) {
        // Offline or schema not deployed yet: keep cache.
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
    if (_remote != null) {
      try {
        await _remote!.from('items').insert(item.toRow());
      } catch (_) {}
    }
  }

  Future<void> update(ClipItem item) async {
    await _local.upsert(item);
    if (_remote != null) {
      try {
        await _remote!
            .from('items')
            .update(item.toRow())
            .eq('id', item.id);
      } catch (_) {}
    }
  }

  Future<void> softDelete(String id) async {
    final item = await getById(id);
    if (item == null) return;
    await update(item.copyWith(deletedAt: DateTime.now().toUtc()));
  }

  /// Client-side keyword search over cached items (title, excerpt, content, tags).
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
