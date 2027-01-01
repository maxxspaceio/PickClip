import 'dart:typed_data';

import 'package:supabase_flutter/supabase_flutter.dart';

import '../models/attachment.dart';
import '../models/clip_item.dart';
import '../models/highlight.dart';
import '../models/item_revision.dart';
import 'association_parser.dart';
import 'remote_item_store.dart';

/// One semantic-search hit returned by the `match_items` RPC.
class SemanticMatch {
  const SemanticMatch({required this.itemId, required this.similarity});

  final String itemId;
  final double similarity;
}

/// Remote read/write against the Supabase `items` table and its tag /
/// collection links.
///
/// RLS already scopes every row to `auth.uid()`, so the API never filters by
/// user id explicitly. The category path also lives on the item row
/// (`category_path`); collection links are synced separately here.
class SupabaseItemsApi implements RemoteItemStore {
  SupabaseItemsApi(this._client);

  final SupabaseClient _client;

  @override
  String? get currentUserId => _client.auth.currentUser?.id;

  String get _userId => _client.auth.currentUser!.id;

  /// Pulls non-deleted items, flattening embedded tag / collection links.
  /// When [sinceMs] is set, rows updated at or after that cursor are returned
  /// (incremental sync). The inclusive boundary replays same-timestamp rows;
  /// remote upsert-by-id and idempotent merge absorb the replay without
  /// duplicates. The first sign-in / empty local cache still pulls the full
  /// library.
  @override
  Future<List<ClipItem>> fetchItems({int? sinceMs}) async {
    final base = _client
        .from('items')
        .select(
          '*, item_tags(tags(id, name)), item_collections(collections(id, name))',
        )
        .isFilter('deleted_at', null);
    final query = sinceMs == null
        ? base.order('updated_at', ascending: false)
        : base
              .gte(
                'updated_at',
                DateTime.fromMillisecondsSinceEpoch(
                  sinceMs,
                  isUtc: true,
                ).toIso8601String(),
              )
              .order('updated_at', ascending: false);
    final rows = await query;
    return _flattenItems(rows);
  }

  /// List projection: pulls metadata without the `content` body so long
  /// articles do not ride on every home-screen refresh.
  @override
  Future<List<ClipItem>> fetchItemSummaries({int? sinceMs}) async {
    final base = _client
        .from('items')
        .select(
          'id, user_id, canonical_url, url, content_hash, title, site_name, '
          'site_favicon, author, published_at, clipped_at, excerpt, '
          'category_path, language, word_count, reading_minutes, metadata, '
          'revision, device_source, deleted_at, created_at, updated_at, '
          'item_tags(tags(id, name)), item_collections(collections(id, name))',
        )
        .isFilter('deleted_at', null);
    final query = sinceMs == null
        ? base.order('updated_at', ascending: false)
        : base
              .gte(
                'updated_at',
                DateTime.fromMillisecondsSinceEpoch(
                  sinceMs,
                  isUtc: true,
                ).toIso8601String(),
              )
              .order('updated_at', ascending: false);
    final rows = await query;
    return _flattenItems(rows);
  }

  /// Pulls rows that carry a non-null `deleted_at` tombstone. Unlike
  /// [fetchItems], these soft-deleted rows are returned so the repository can
  /// remove stale local copies; [sinceMs] applies to the deletion's
  /// `updated_at` for incremental tombstone feeds.
  @override
  Future<List<ClipItem>> fetchDeletedItems({int? sinceMs}) async {
    final base = _client
        .from('items')
        .select(
          '*, item_tags(tags(id, name)), item_collections(collections(id, name))',
        )
        .not('deleted_at', 'is', null);
    final query = sinceMs == null
        ? base.order('updated_at', ascending: false)
        : base
              .gte(
                'updated_at',
                DateTime.fromMillisecondsSinceEpoch(
                  sinceMs,
                  isUtc: true,
                ).toIso8601String(),
              )
              .order('updated_at', ascending: false);
    final rows = await query;
    return _flattenItems(rows);
  }

  List<ClipItem> _flattenItems(List<dynamic> rows) {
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

  /// Inserts or updates the item row, then reconciles its tag and collection
  /// links.
  @override
  Future<void> upsertItem(ClipItem item) async {
    await _client.from('items').upsert(item.toRow());
    await _syncTags(item);
    await _syncCollections(item);
  }

  /// Marks the item as deleted on the remote (soft-delete tombstone).
  @override
  Future<void> tombstone(String id) async {
    await _client
        .from('items')
        .update({'deleted_at': DateTime.now().toUtc().toIso8601String()})
        .eq('id', id);
  }

  /// Replaces the embedding row for an item (re-embedding after an edit).
  /// The vector must match the column dimension (1024 for bge-m3).
  @override
  Future<void> upsertEmbedding({
    required String itemId,
    required List<double> vector,
    required String model,
    required int dims,
  }) async {
    await _client.from('embeddings').delete().eq('item_id', itemId);
    await _client.from('embeddings').insert({
      'user_id': _userId,
      'item_id': itemId,
      'embedding': _vectorLiteral(vector),
      'embedding_model': model,
      'dims': dims,
    });
  }

  /// Calls the `match_items` RPC and returns hits ordered by similarity.
  @override
  Future<List<SemanticMatch>> semanticSearch({
    required List<double> queryEmbedding,
    int matchCount = 20,
    double minSimilarity = 0.35,
  }) async {
    final rows = await _client.rpc(
      'match_items',
      params: {
        'query_embedding': _vectorLiteral(queryEmbedding),
        'match_count': matchCount,
        'min_similarity': minSimilarity,
      },
    );
    final matches = <SemanticMatch>[];
    for (final raw in (rows as List)) {
      final row = Map<String, dynamic>.from(raw as Map);
      matches.add(
        SemanticMatch(
          itemId: row['item_id'] as String,
          similarity: (row['similarity'] as num?)?.toDouble() ?? 0,
        ),
      );
    }
    return matches;
  }

  /// Upserts a version snapshot into `item_revisions`. The `user_id` column
  /// is NOT NULL and RLS checks `auth.uid() = user_id`, so it is supplied
  /// explicitly alongside the row payload.
  @override
  Future<void> upsertRevision(ItemRevision revision) async {
    final row = revision.toRow()..['user_id'] = _userId;
    await _client.from('item_revisions').upsert(row);
  }

  /// Pulls all revisions for the signed-in user; RLS scopes the rows.
  @override
  Future<List<ItemRevision>> fetchRevisions() async {
    final rows = await _client
        .from('item_revisions')
        .select()
        .order('revision', ascending: false);
    return rows
        .map((r) => ItemRevision.fromRow(Map<String, dynamic>.from(r as Map)))
        .toList();
  }

  /// Upserts a highlight row. `user_id` is supplied explicitly because RLS
  /// checks `auth.uid() = user_id`; the row payload mirrors [Highlight.toRow].
  @override
  Future<void> upsertHighlight(Highlight highlight) async {
    final row = highlight.toRow()..['user_id'] = _userId;
    await _client.from('highlights').upsert(row);
  }

  /// Soft-deletes a highlight on the remote (tombstone, like items).
  @override
  Future<void> deleteHighlight(String id) async {
    await _client
        .from('highlights')
        .update({'deleted_at': DateTime.now().toUtc().toIso8601String()})
        .eq('id', id);
  }

  /// Pulls all highlights for the signed-in user, including soft-deleted
  /// rows so the repository can propagate tombstones.
  @override
  Future<List<Highlight>> fetchHighlights() async {
    final rows = await _client
        .from('highlights')
        .select()
        .order('created_at', ascending: false);
    return rows
        .map((r) => Highlight.fromRow(Map<String, dynamic>.from(r as Map)))
        .toList();
  }

  /// Upserts an attachment metadata row. `user_id` is supplied explicitly
  /// because RLS checks `auth.uid() = user_id`; the row payload mirrors
  /// [Attachment.toRow].
  @override
  Future<void> upsertAttachment(Attachment attachment) async {
    final row = attachment.toRow()..['user_id'] = _userId;
    await _client.from('attachments').upsert(row);
  }

  /// Soft-deletes an attachment on the remote (tombstone, like highlights).
  @override
  Future<void> deleteAttachment(String id) async {
    await _client
        .from('attachments')
        .update({'deleted_at': DateTime.now().toUtc().toIso8601String()})
        .eq('id', id);
  }

  /// Pulls all attachments for the signed-in user, including soft-deleted
  /// rows so the repository can propagate tombstones.
  @override
  Future<List<Attachment>> fetchAttachments() async {
    final rows = await _client
        .from('attachments')
        .select()
        .order('created_at', ascending: false);
    return rows
        .map((r) => Attachment.fromRow(Map<String, dynamic>.from(r as Map)))
        .toList();
  }

  /// Uploads the file bytes to the private `attachments` Storage bucket at
  /// [storagePath] (must start with `<user_id>/` to satisfy the RLS policy).
  /// Returns the bucket-relative path on success.
  @override
  Future<String> uploadAttachmentBytes({
    required String storagePath,
    required List<int> bytes,
    String? mimeType,
  }) async {
    await _client.storage
        .from('attachments')
        .uploadBinary(
          storagePath,
          Uint8List.fromList(bytes),
          fileOptions: FileOptions(
            contentType: mimeType ?? 'application/octet-stream',
            upsert: true,
          ),
        );
    return storagePath;
  }

  @override
  Future<String> createAttachmentSignedUrl(
    String storagePath, {
    int expiresInSeconds = 3600,
  }) {
    return _client.storage
        .from('attachments')
        .createSignedUrl(storagePath, expiresInSeconds);
  }

  /// pgvector accepts a bracketed comma-separated literal, e.g. [0.1,0.2].
  static String _vectorLiteral(List<double> v) =>
      '[${v.map((e) => e.toString()).join(',')}]';

  /// Ensures a tag row exists per tag name, then replaces `item_tags` links.
  Future<void> _syncTags(ClipItem item) async {
    await _client.from('item_tags').delete().eq('item_id', item.id);
    final desired = _normalizedNames(item.tagIds);
    if (desired.isEmpty) return;

    final existing = await _client
        .from('tags')
        .select('id, name')
        .eq('user_id', _userId);
    final plan = reconcileNames(desired, existing);
    final byName = Map<String, String>.from(plan.nameToId);

    for (final name in plan.missing) {
      final inserted = await _client
          .from('tags')
          .insert({'user_id': _userId, 'name': name, 'is_auto': true})
          .select()
          .single();
      byName[name] = inserted['id'] as String;
    }

    final links = [
      for (final name in desired)
        {'item_id': item.id, 'tag_id': byName[name], 'source': 'auto'},
    ];
    await _client.from('item_tags').insert(links);
  }

  /// Ensures a collection row exists per collection name, then replaces
  /// `item_collections` links.
  Future<void> _syncCollections(ClipItem item) async {
    await _client.from('item_collections').delete().eq('item_id', item.id);
    final desired = _normalizedNames(item.collectionIds);
    if (desired.isEmpty) return;

    final existing = await _client
        .from('collections')
        .select('id, name')
        .eq('user_id', _userId);
    final plan = reconcileNames(desired, existing);
    final byName = Map<String, String>.from(plan.nameToId);

    for (final name in plan.missing) {
      final inserted = await _client
          .from('collections')
          .insert({'user_id': _userId, 'name': name, 'path': name})
          .select()
          .single();
      byName[name] = inserted['id'] as String;
    }

    final links = [
      for (final name in desired)
        {'item_id': item.id, 'collection_id': byName[name], 'source': 'manual'},
    ];
    await _client.from('item_collections').insert(links);
  }

  /// Trims, de-duplicates and drops blank names from a local name list.
  static List<String> _normalizedNames(List<String> names) {
    final seen = <String>{};
    final result = <String>[];
    for (final raw in names) {
      final name = raw.trim();
      if (name.isEmpty || seen.contains(name)) continue;
      seen.add(name);
      result.add(name);
    }
    return result;
  }
}
