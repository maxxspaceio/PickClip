/// A file attached to an item (screenshot, image or generic file). The file
/// bytes live in the Supabase Storage `attachments` bucket; this row only
/// stores metadata and the bucket-relative `storage_path`. Mirrors the
/// `public.attachments` table (see supabase/migrations/0001_init.sql).
class Attachment {
  const Attachment({
    required this.id,
    required this.userId,
    required this.itemId,
    required this.kind,
    required this.storagePath,
    this.fileName,
    this.mimeType,
    this.sizeBytes,
    this.createdAt,
    this.deletedAt,
  });

  final String id;
  final String userId;
  final String itemId;

  /// screenshot | image | file | snapshot
  final String kind;

  /// Bucket-relative path, e.g. `<user_id>/<item_id>/<uuid>-name.png`.
  /// Local-only rows use a `local://` prefix until uploaded.
  final String storagePath;
  final String? fileName;
  final String? mimeType;
  final int? sizeBytes;
  final DateTime? createdAt;
  final DateTime? deletedAt;

  factory Attachment.fromRow(Map<String, dynamic> row) => Attachment(
        id: row['id'] as String,
        userId: row['user_id'] as String? ?? 'local-user',
        itemId: row['item_id'] as String,
        kind: (row['kind'] as String?) ?? 'image',
        storagePath: row['storage_path'] as String,
        fileName: row['file_name'] as String?,
        mimeType: row['mime_type'] as String?,
        sizeBytes: (row['size_bytes'] as num?)?.toInt(),
        createdAt: DateTime.tryParse(row['created_at'] as String? ?? ''),
        deletedAt: DateTime.tryParse(row['deleted_at'] as String? ?? ''),
      );

  Map<String, dynamic> toRow() {
    return {
      'id': id,
      'user_id': userId,
      'item_id': itemId,
      'kind': kind,
      'storage_path': storagePath,
      'file_name': fileName,
      'mime_type': mimeType,
      'size_bytes': sizeBytes,
      'created_at': (createdAt ?? DateTime.now().toUtc()).toIso8601String(),
      'deleted_at': deletedAt?.toIso8601String(),
    };
  }

  Attachment copyWith({
    String? storagePath,
    String? fileName,
    String? mimeType,
    int? sizeBytes,
    DateTime? deletedAt,
  }) {
    return Attachment(
      id: id,
      userId: userId,
      itemId: itemId,
      kind: kind,
      storagePath: storagePath ?? this.storagePath,
      fileName: fileName ?? this.fileName,
      mimeType: mimeType ?? this.mimeType,
      sizeBytes: sizeBytes ?? this.sizeBytes,
      createdAt: createdAt,
      deletedAt: deletedAt ?? this.deletedAt,
    );
  }

  /// True when the row has been uploaded to the remote Storage bucket;
  /// local-only rows (no upload yet) are not backfilled as remote metadata.
  bool get isUploaded => !storagePath.startsWith('local://');
}
