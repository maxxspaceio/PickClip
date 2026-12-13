class Attachment {
  const Attachment({
    required this.id,
    required this.userId,
    required this.itemId,
    required this.kind,
    required this.storagePath,
    this.mimeType,
    this.sizeBytes,
  });

  final String id;
  final String userId;
  final String itemId;
  final String kind; // screenshot | image | file | snapshot
  final String storagePath;
  final String? mimeType;
  final int? sizeBytes;

  factory Attachment.fromRow(Map<String, dynamic> row) => Attachment(
        id: row['id'] as String,
        userId: row['user_id'] as String,
        itemId: row['item_id'] as String,
        kind: (row['kind'] as String?) ?? 'image',
        storagePath: row['storage_path'] as String,
        mimeType: row['mime_type'] as String?,
        sizeBytes: (row['size_bytes'] as num?)?.toInt(),
      );
}
