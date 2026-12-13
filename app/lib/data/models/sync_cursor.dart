/// Per-device incremental sync cursor stored in `sync_cursors`.
class SyncCursor {
  const SyncCursor({
    required this.id,
    required this.userId,
    required this.deviceId,
    required this.lastSyncedAt,
    this.lastRevision = 0,
  });

  final String id;
  final String userId;
  final String deviceId;
  final DateTime lastSyncedAt;
  final int lastRevision;

  factory SyncCursor.fromRow(Map<String, dynamic> row) => SyncCursor(
        id: row['id'] as String,
        userId: row['user_id'] as String,
        deviceId: row['device_id'] as String,
        lastSyncedAt:
            DateTime.tryParse('${row['last_synced_at']}') ?? DateTime.now().toUtc(),
        lastRevision: (row['last_revision'] as num?)?.toInt() ?? 0,
      );
}
