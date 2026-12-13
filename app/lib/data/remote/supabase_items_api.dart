import 'package:supabase_flutter/supabase_flutter.dart';

import '../models/clip_item.dart';
import 'association_parser.dart';

/// Remote read/write against the Supabase `items` table and its tag links.
///
/// RLS already scopes every row to `auth.uid()`, so the API never filters by
/// user id explicitly. Collection links are not synced in the MVP: the
/// category path lives on the item row (`category_path`); see app README.
class SupabaseItemsApi {
  SupabaseItemsApi(this._client);

  final SupabaseClient _client;

  String get _userId => _client.auth.currentUser!.id;

  /// Pulls non-deleted items, flattening embedded tag / collection links.
  Future<List<ClipItem>> fetchItems() async {
    final rows = await _client
        .from('items')
        .select(
          '*, item_tags(tags(id, name)), item_collections(collections(id, name))',
        )
        .isFilter('deleted_at', null)
        .order('updated_at', ascending: false);

    final items = <ClipItem>[];
    for (final raw in rows) {
      final row = Map<String, dynamic>.from(raw as Map);
      row['tags'] = AssociationCodec.namesFromLinks(
        row['item_tags'] as List?,
        'tags',
      );
      row['collections'] = AssociationCodec.namesFromLinks(
        row['item_collections'] as List?,
        'collections',
      );
      items.add(ClipItem.fromRow(row));
    }
    return items;
  }

  /// Inserts or updates the item row, then reconciles its tag links.
  Future<void> upsertItem(ClipItem item) async {
    await _client.from('items').upsert(item.toRow());
    await _syncTags(item);
  }

  /// Marks the item as deleted on the remote (soft-delete tombstone).
  Future<void> tombstone(String id) async {
    await _client
        .from('items')
        .update({'deleted_at': DateTime.now().toUtc().toIso8601String()})
        .eq('id', id);
  }

  /// Ensures a tag row exists per tag name, then replaces `item_tags` links.
  Future<void> _syncTags(ClipItem item) async {
    await _client.from('item_tags').delete().eq('item_id', item.id);
    if (item.tagIds.isEmpty) return;

    final existing = await _client
        .from('tags')
        .select('id, name')
        .eq('user_id', _userId);
    final byName = <String, String>{
      for (final tag in existing)
        tag['name'] as String: tag['id'] as String,
    };

    for (final name in item.tagIds) {
      if (!byName.containsKey(name)) {
        final inserted = await _client
            .from('tags')
            .insert({
              'user_id': _userId,
              'name': name,
              'is_auto': true,
            })
            .select()
            .single();
        byName[name] = inserted['id'] as String;
      }
    }

    final links = [
      for (final name in item.tagIds)
        {
          'item_id': item.id,
          'tag_id': byName[name],
          'source': 'auto',
        },
    ];
    await _client.from('item_tags').insert(links);
  }
}
