import '../models/attachment.dart';
import '../models/clip_item.dart';
import '../models/highlight.dart';
import '../models/item_revision.dart';
import 'supabase_items_api.dart' show SemanticMatch;

/// Remote sync surface used by [ItemRepository]. [SupabaseItemsApi] is the
/// production implementation; tests can supply a fake.
abstract class RemoteItemStore {
  /// Authenticated remote user id, when available. Used to namespace local
  /// per-account sync cursors.
  String? get currentUserId => null;

  /// Pulls non-deleted items. [sinceMs] (UTC epoch ms) enables an incremental
  /// `updated_at >` cursor; a null value keeps the full pull for first sync.
  Future<List<ClipItem>> fetchItems({int? sinceMs});

  /// Pulls item metadata only (no `content` body) for list projections. The
  /// remote implementation drops the body column; fakes may reuse [fetchItems].
  Future<List<ClipItem>> fetchItemSummaries({int? sinceMs}) =>
      fetchItems(sinceMs: sinceMs);

  /// Pulls remote soft-deleted (tombstoned) items so the repository can purge
  /// local copies removed on another device. The default empty list keeps
  /// local-only stores and test fakes without a deletion feed.
  Future<List<ClipItem>> fetchDeletedItems({int? sinceMs}) async =>
      const <ClipItem>[];

  Future<void> upsertItem(ClipItem item);

  Future<void> tombstone(String id);

  Future<void> upsertEmbedding({
    required String itemId,
    required List<double> vector,
    required String model,
    required int dims,
  });

  Future<List<SemanticMatch>> semanticSearch({
    required List<double> queryEmbedding,
    int matchCount = 20,
    double minSimilarity = 0.35,
  });

  /// Upserts one version snapshot into the remote `item_revisions` table.
  Future<void> upsertRevision(ItemRevision revision);

  /// Pulls all revisions owned by the signed-in user (RLS scopes the rows).
  Future<List<ItemRevision>> fetchRevisions();

  /// Upserts one highlight into the remote `highlights` table.
  Future<void> upsertHighlight(Highlight highlight) async {}

  /// Soft-deletes a highlight on the remote (sets deleted_at).
  Future<void> deleteHighlight(String id) async {}

  /// Pulls all highlights owned by the signed-in user, including soft-deleted
  /// rows so the caller can propagate tombstones.
  Future<List<Highlight>> fetchHighlights() async => const [];

  /// Upserts one attachment metadata row into the remote `attachments` table.
  Future<void> upsertAttachment(Attachment attachment) async {}

  /// Soft-deletes an attachment on the remote (sets deleted_at).
  Future<void> deleteAttachment(String id) async {}

  /// Pulls all attachments owned by the signed-in user, including soft-deleted
  /// rows so the caller can propagate tombstones.
  Future<List<Attachment>> fetchAttachments() async => const [];

  /// Uploads file bytes to the remote Storage bucket and returns the
  /// bucket-relative path. Returns null when the backend does not support
  /// binary upload (tests / local-only mode); the caller then keeps a
  /// local-only placeholder path.
  Future<String?> uploadAttachmentBytes({
    required String storagePath,
    required List<int> bytes,
    String? mimeType,
  }) async => null;

  /// Creates a short-lived URL for reading a private Storage attachment.
  /// Returns null when the backend or auth state does not support it.
  Future<String?> createAttachmentSignedUrl(
    String storagePath, {
    int expiresInSeconds = 3600,
  }) async => null;
}
