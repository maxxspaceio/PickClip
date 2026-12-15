import '../models/clip_item.dart';
import '../models/item_revision.dart';
import 'supabase_items_api.dart' show SemanticMatch;

/// Remote sync surface used by [ItemRepository]. [SupabaseItemsApi] is the
/// production implementation; tests can supply a fake.
abstract class RemoteItemStore {
  Future<List<ClipItem>> fetchItems();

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
}
