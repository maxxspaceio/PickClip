/// A snapshot of an item's state before a local edit. Mirrors the Supabase
/// `item_revisions` table (see supabase/migrations/0001_init.sql) and powers
/// version history / restore.
class ItemRevision {
  const ItemRevision({
    required this.id,
    required this.itemId,
    required this.revision,
    required this.snapshot,
    this.changedBy,
    required this.createdAt,
  });

  final String id;
  final String itemId;
  final int revision;

  /// Full item row snapshot (same shape as [ClipItem.toRow], including
  /// `tags` / `collections` lists for local restore).
  final Map<String, dynamic> snapshot;
  final String? changedBy;
  final DateTime createdAt;

  factory ItemRevision.fromRow(Map<String, dynamic> row) {
    return ItemRevision(
      id: row['id'] as String,
      itemId: row['item_id'] as String,
      revision: (row['revision'] as num?)?.toInt() ?? 1,
      snapshot: (row['snapshot'] as Map?)?.cast<String, dynamic>() ?? {},
      changedBy: row['changed_by'] as String?,
      createdAt: DateTime.tryParse(row['created_at'] as String? ?? '') ??
          DateTime.now().toUtc(),
    );
  }

  Map<String, dynamic> toRow() {
    return {
      'id': id,
      'item_id': itemId,
      'revision': revision,
      'snapshot': snapshot,
      'changed_by': changedBy,
      'created_at': createdAt.toIso8601String(),
    };
  }
}
