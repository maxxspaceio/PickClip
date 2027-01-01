import 'dart:io';

import 'package:uuid/uuid.dart';

import '../local/local_store.dart';
import '../models/attachment.dart';
import '../models/clip_item.dart';
import '../models/highlight.dart';
import '../models/item_revision.dart';
import '../remote/remote_item_store.dart';
import '../remote/supabase_items_api.dart' show SemanticMatch;
import '../sync/attachment_paths.dart';
import '../../services/attachments/attachment_upload_result.dart';
import '../sync/item_conflict_merger.dart';

/// Reads/writes clipped items. Local cache is the source of truth offline;
/// the remote Supabase table mirrors it once signed in. Every remote call is
/// best-effort: failures are recorded in [lastError] and the cache keeps
/// working without a network connection.
class ItemRepository {
  ItemRepository({LocalStore? local, RemoteItemStore? remote})
    : _local = local ?? LazyLocalStore(),
      // ignore: prefer_initializing_formals
      _remote = remote;

  final LocalStore _local;
  final RemoteItemStore? _remote;

  /// Whether a remote store is attached (signed-in sync enabled).
  RemoteItemStore? get remote => _remote;

  /// Last remote failure, for diagnostics in the settings screen. Null when
  /// the last operation succeeded or no remote call was attempted.
  Object? lastError;

  /// Tombstone RPCs already in flight from the delete path. Sync pulls can
  /// otherwise observe the pending marker and duplicate the same write.
  final Set<String> _tombstonesInFlight = {};

  Future<List<ClipItem>> fetchLocal() async {
    final cached = (await _local.loadItems())
        .where((e) => !e.isDeleted)
        .toList();
    cached.sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
    return cached;
  }

  Future<List<ClipItem>> fetchAll() async {
    if (_remote != null) {
      try {
        // Retry tombstones that failed on the delete path before pulling the
        // deletion feed. The feed only purges local rows after the remote has
        // the tombstone and its cursor has advanced.
        await _syncPendingTombstones();
        // Incremental pull: only rows changed after the local cursor, unless
        // the local cache is empty (first sync after install / fresh device).
        final localCursor = await _local.latestUpdatedAtMs();
        final remoteItems = await _remote.fetchItems(
          sinceMs: localCursor == 0 ? null : localCursor,
        );
        final localRows = await _local.loadItems();
        final localById = {for (final e in localRows) e.id: e};

        // Read all merge bases in one batch instead of one query per row.
        final bases = await _local.loadSyncBases(remoteItems.map((e) => e.id));
        final settledBases = <ClipItem>[];

        for (final remoteItem in remoteItems) {
          final local = localById[remoteItem.id];
          if (local == null) {
            await _local.upsert(remoteItem);
            settledBases.add(remoteItem);
            continue;
          }
          // With a stored base snapshot, use true 3-way merge (only the side
          // that changed since the base wins); fall back to field-level LWW
          // when no base exists yet.
          final base = bases[remoteItem.id];
          final result = base == null
              ? ItemConflictMerger.merge(local: local, remote: remoteItem)
              : ItemConflictMerger.mergeThreeWay(
                  base: base,
                  local: local,
                  remote: remoteItem,
                );
          await _local.upsert(result.merged);
          var pushed = false;
          if (result.localWon) {
            try {
              await _remote.upsertItem(result.merged);
              pushed = true;
              lastError = null;
            } catch (e) {
              lastError = e;
            }
          }
          // Advance the base only when the merged state is settled: remote
          // fully won, or local won and was pushed successfully. A failed
          // push keeps the old base so the next pull retries.
          if (!result.localWon || pushed) {
            settledBases.add(result.merged);
          }
        }
        if (settledBases.isNotEmpty) {
          await _local.saveSyncBases(settledBases);
        }
        await _reconcileRemoteDeletions(_remote, localRows);
        lastError = null;
      } catch (e) {
        lastError = e;
      }
      // Best-effort revision reconciliation; a failure never blocks item load.
      await syncRevisions();
      // Best-effort highlight reconciliation; a failure never blocks item load.
      await syncHighlights();
      // Best-effort attachment reconciliation; a failure never blocks item load.
      await syncAttachments();
    }
    return fetchLocal();
  }

  /// Pulls only remote rows changed after the local cursor and merges them
  /// into the local cache. Used by realtime event patching; throws on remote
  /// failure so the caller can fall back to a full [fetchAll] reconciliation.
  Future<List<ClipItem>> fetchChangedSinceLocalCursor() async {
    final remote = _remote;
    if (remote == null) return fetchLocal();
    await _syncPendingTombstones();
    final localCursor = await _local.latestUpdatedAtMs();
    final remoteItems = await remote.fetchItems(
      sinceMs: localCursor == 0 ? null : localCursor,
    );
    final localRows = await _local.loadItems();
    final localById = {for (final e in localRows) e.id: e};
    final bases = await _local.loadSyncBases(remoteItems.map((e) => e.id));
    final settledBases = <ClipItem>[];

    for (final remoteItem in remoteItems) {
      final local = localById[remoteItem.id];
      if (local == null) {
        await _local.upsert(remoteItem);
        settledBases.add(remoteItem);
        continue;
      }
      final base = bases[remoteItem.id];
      final result = base == null
          ? ItemConflictMerger.merge(local: local, remote: remoteItem)
          : ItemConflictMerger.mergeThreeWay(
              base: base,
              local: local,
              remote: remoteItem,
            );
      await _local.upsert(result.merged);
      var pushed = false;
      if (result.localWon) {
        try {
          await remote.upsertItem(result.merged);
          pushed = true;
          lastError = null;
        } catch (e) {
          lastError = e;
        }
      }
      if (!result.localWon || pushed) {
        settledBases.add(result.merged);
      }
    }
    if (settledBases.isNotEmpty) {
      await _local.saveSyncBases(settledBases);
    }
    await _reconcileRemoteDeletions(remote, localRows);
    lastError = null;
    return fetchLocal();
  }

  /// Removes local copies of items soft-deleted on another device. The feed
  /// is reconciled idempotently: an absent local row is a no-op, and an empty
  /// deletion list leaves the local cache untouched. A newer local edit wins
  /// over the tombstone and is pushed back as a resurrection; a failed
  /// resurrection does not advance the deletion cursor past that tombstone.
  /// Tombstone propagation for local deletes follows the same soft-delete
  /// semantics as highlights and attachments.
  Future<void> _reconcileRemoteDeletions(
    RemoteItemStore remote,
    List<ClipItem> localRows,
  ) async {
    final cursorKey =
        'item_deletion_cursor:${remote.currentUserId ?? 'anonymous'}';
    final storedCursor = await _local.readSyncMeta(cursorKey);
    final sinceMs = (storedCursor == null || storedCursor == 0)
        ? null
        : storedCursor;
    final deleted = await remote.fetchDeletedItems(sinceMs: sinceMs);
    if (deleted.isEmpty) return;

    final localById = {for (final local in localRows) local.id: local};
    var latestDeletedMs = sinceMs ?? 0;
    for (final tombstone in deleted) {
      final ms = tombstone.updatedAt.millisecondsSinceEpoch;
      final local = localById[tombstone.id];
      if (local == null) {
        if (ms > latestDeletedMs) latestDeletedMs = ms;
        continue;
      }

      // A deletion feed must not erase an edit made after the remote deletion.
      // The conflict merger applies the same tombstone/LWW rule as the active
      // item pull: a newer local edit survives and is pushed back as a
      // resurrection. Older local copies and already-soft-deleted rows are
      // purged from the local cache.
      final merge = local.isDeleted
          ? MergeResult(
              merged: tombstone,
              conflictFields: const ['deleted_at'],
              localWon: false,
            )
          : ItemConflictMerger.merge(local: local, remote: tombstone);
      var processed = true;
      if (merge.localWon) {
        try {
          await remote.upsertItem(merge.merged);
          await _local.saveSyncBases([merge.merged]);
          lastError = null;
        } catch (e) {
          // Keep the cursor before this tombstone so the next pull replays
          // the deletion feed and retries the resurrection push.
          lastError = e;
          processed = false;
        }
      } else {
        await _local.delete(tombstone.id);
      }

      if (processed && ms > latestDeletedMs) latestDeletedMs = ms;
    }
    // Advance only after every processed tombstone succeeds. A failed
    // resurrection leaves the cursor before that tombstone so the next pull
    // replays the feed and retries. A zero cursor means no deletion was
    // processed successfully; keep the initial full-feed state.
    if (latestDeletedMs > 0) {
      await _local.writeSyncMeta(cursorKey, latestDeletedMs);
    }
  }

  Future<ClipItem?> getById(String id) => _local.getItemById(id);

  Future<void> add(ClipItem item) async {
    await _local.upsert(item);
    // Local-only clips stay on-device: skip the initial remote upsert.
    if (isLocalOnly(item)) return;
    await _runRemote(() => _remote!.upsertItem(item));
  }

  /// Local edit path. When the incoming item changes content relative to the
  /// cached version, the pre-edit state is snapshotted into `item_revisions`
  /// and the revision number is bumped. Remote sync pulls go through
  /// [fetchAll] / [pushLocalToRemote] and do not create snapshots.
  Future<void> update(ClipItem item) async {
    final existing = await getById(item.id);
    ClipItem toSave = item;
    // Preserve the local-only marker when an enrichment / detail edit writes
    // back the row; the guard below keeps it off the remote upsert path.
    if (existing != null && isLocalOnly(existing) && !isLocalOnly(item)) {
      toSave = item.copyWith(metadata: {...item.metadata, 'localOnly': true});
    }
    ItemRevision? snapshot;
    if (existing != null && _contentChanged(existing, item)) {
      snapshot = ItemRevision(
        id: const Uuid().v4(),
        itemId: existing.id,
        revision: existing.revision,
        snapshot: _snapshotRow(existing),
        changedBy: 'local',
        createdAt: DateTime.now().toUtc(),
      );
      await _local.saveRevision(snapshot);
      toSave = item.copyWith(revision: existing.revision + 1);
    }
    await _local.upsert(toSave);
    if (!isLocalOnly(toSave)) {
      await _runRemote(() => _remote!.upsertItem(toSave));
    }
    // Push the pre-edit snapshot best-effort; a failure is backfilled by
    // [syncRevisions] on the next sync.
    if (snapshot != null) {
      await _runRemote(() => _remote!.upsertRevision(snapshot!));
    }
  }

  /// Revisions of an item, newest first.
  Future<List<ItemRevision>> listRevisions(String itemId) =>
      _local.loadRevisions(itemId);

  /// Restores a past revision: the current state is snapshotted first, then
  /// the chosen snapshot becomes the new current version with a bumped
  /// revision. Returns the restored item, or null if the revision is missing.
  Future<ClipItem?> restoreRevision(String itemId, String revisionId) async {
    final revisions = await _local.loadRevisions(itemId);
    ItemRevision? target;
    for (final r in revisions) {
      if (r.id == revisionId) {
        target = r;
        break;
      }
    }
    if (target == null) return null;

    final current = await getById(itemId);
    ItemRevision? restoreSnapshot;
    if (current != null) {
      restoreSnapshot = ItemRevision(
        id: const Uuid().v4(),
        itemId: itemId,
        revision: current.revision,
        snapshot: _snapshotRow(current),
        changedBy: 'restore',
        createdAt: DateTime.now().toUtc(),
      );
      await _local.saveRevision(restoreSnapshot);
    }

    final restored = ClipItem.fromRow(target.snapshot);
    final next = restored.copyWith(
      revision: (current?.revision ?? restored.revision) + 1,
    );
    await _local.upsert(next);
    await _runRemote(() => _remote!.upsertItem(next));
    if (restoreSnapshot != null) {
      await _runRemote(() => _remote!.upsertRevision(restoreSnapshot!));
    }
    return next;
  }

  /// Fields that count as a content change worth a revision snapshot.
  static bool _contentChanged(ClipItem old, ClipItem next) {
    return old.title != next.title ||
        old.content != next.content ||
        old.excerpt != next.excerpt ||
        old.categoryPath != next.categoryPath ||
        !_sameList(old.tagIds, next.tagIds) ||
        !_sameList(old.collectionIds, next.collectionIds);
  }

  static bool _sameList(List<String> a, List<String> b) =>
      a.length == b.length && a.every((e) => b.contains(e));

  /// Full row snapshot including tag/collection lists (toRow omits them).
  static Map<String, dynamic> _snapshotRow(ClipItem item) {
    final row = item.toRow();
    row['tags'] = item.tagIds;
    row['collections'] = item.collectionIds;
    return row;
  }

  Future<void> softDelete(String id) async {
    final item = await getById(id);
    if (item == null) return;
    final canSync = !isLocalOnly(item);
    final tombstoned = item.copyWith(
      deletedAt: DateTime.now().toUtc(),
      metadata: {
        ...item.metadata,
        // A missing marker is treated as pending for rows deleted by older
        // builds, whose initial tombstone result was not persisted.
        if (canSync) deleteSyncPendingMetadataKey: true,
      },
    );
    await _local.upsert(tombstoned);
    if (canSync) {
      await _pushTombstone(tombstoned);
    }
  }

  /// Best-effort write of an item's embedding to the remote `embeddings`
  /// table. Failures are recorded but never block clipping.
  Future<void> upsertEmbedding({
    required String itemId,
    required List<double> vector,
    required String model,
    required int dims,
  }) async {
    final remote = _remote;
    if (remote == null) return;
    await _runRemote(
      () => remote.upsertEmbedding(
        itemId: itemId,
        vector: vector,
        model: model,
        dims: dims,
      ),
    );
  }

  /// Pushes local-only items (created before sign-in, whose [ClipItem.userId]
  /// differs from [userId]) to the remote after login. Each item is reassigned
  /// to [userId], upserted remotely, and the local cache is updated. Best-effort:
  /// a failure on one item is recorded in [lastError] and skipped; returns the
  /// number successfully pushed. Idempotent — already-synced items are skipped.
  Future<int> pushLocalToRemote(String userId) async {
    final remote = _remote;
    if (remote == null) return 0;
    final local = await _local.loadItems();
    final pending = local
        .where((e) => e.userId != userId && !isLocalOnly(e) && !e.isDeleted)
        .toList();
    var pushed = 0;
    var hadFailure = false;
    for (final item in pending) {
      try {
        final reassigned = item.copyWith(userId: userId);
        await remote.upsertItem(reassigned);
        await _local.upsert(reassigned);
        pushed++;
      } catch (e) {
        hadFailure = true;
        lastError = e;
      }
    }
    if (!hadFailure) lastError = null;
    return pushed;
  }

  /// Reconciles version history with the remote `item_revisions` table:
  /// remote-only snapshots are merged into local history, and local-only
  /// snapshots (created before sign-in or after a failed push) are pushed up.
  /// Idempotent by revision id; best-effort — a failure records [lastError]
  /// and returns the number of revisions pushed.
  Future<int> syncRevisions() async {
    final remote = _remote;
    if (remote == null) return 0;
    try {
      final remoteRevs = await remote.fetchRevisions();
      final remoteIds = remoteRevs.map((e) => e.id).toSet();
      // Merge remote-only snapshots into local history.
      for (final r in remoteRevs) {
        final local = await _local.loadRevisions(r.itemId);
        if (!local.any((e) => e.id == r.id)) {
          await _local.saveRevision(r);
        }
      }
      // Backfill local snapshots missing on the remote. Revisions of a
      // soft-deleted or local-only item stay local so no orphan history rows
      // are pushed for a row that never leaves the device.
      var pushed = 0;
      final localItems = await _local.loadItems();
      for (final item in localItems) {
        if (item.isDeleted || isLocalOnly(item)) continue;
        final revs = await _local.loadRevisions(item.id);
        for (final r in revs) {
          if (!remoteIds.contains(r.id)) {
            await remote.upsertRevision(r);
            pushed++;
          }
        }
      }
      lastError = null;
      return pushed;
    } catch (e) {
      lastError = e;
      return 0;
    }
  }

  /// Adds a highlight locally and pushes it to the remote best-effort.
  /// Returns the created highlight. When the same [quote] repeats in the body,
  /// [occurrence] (1-based) records which occurrence was selected; it is kept
  /// in the highlight's `position` map so no schema change is required.
  Future<Highlight> addHighlight({
    required String itemId,
    required String quote,
    String? context,
    String? color,
    String? userId,
    int? occurrence,
  }) async {
    final now = DateTime.now().toUtc();
    final trimmedQuote = quote.trim();
    final position = (occurrence != null && occurrence > 1)
        ? <String, dynamic>{'occurrence': occurrence}
        : null;
    final highlight = Highlight(
      id: const Uuid().v4(),
      userId: userId ?? 'local-user',
      itemId: itemId,
      quote: trimmedQuote,
      context: context?.trim().isEmpty == true ? null : context?.trim(),
      position: position,
      color: color,
      createdAt: now,
      updatedAt: now,
    );
    await _local.saveHighlight(highlight);
    await _runRemote(() => _remote!.upsertHighlight(highlight));
    return highlight;
  }

  /// Hard-deletes the highlight locally and soft-deletes it on the remote.
  Future<void> deleteHighlight(String id) async {
    await _local.deleteHighlight(id);
    await _runRemote(() => _remote!.deleteHighlight(id));
  }

  /// Lists active highlights for an item, newest first.
  Future<List<Highlight>> listHighlights(String itemId) =>
      _local.loadHighlights(itemId);

  /// Reconciles highlights with the remote `highlights` table: remote-only
  /// active rows are merged into local, remote soft-deleted rows are removed
  /// locally, and local-only rows are pushed up. Idempotent by highlight id;
  /// best-effort — a failure records [lastError] and returns 0.
  Future<int> syncHighlights() async {
    final remote = _remote;
    if (remote == null) return 0;
    try {
      final remoteRows = await remote.fetchHighlights();
      final localRows = await _local.loadAllHighlights();
      final localById = {for (final h in localRows) h.id: h};
      final remoteIds = remoteRows.map((e) => e.id).toSet();

      // Remote soft-deleted rows remove the local copy; remote active rows
      // missing locally are merged in.
      for (final r in remoteRows) {
        if (r.deletedAt != null) {
          if (localById.containsKey(r.id)) {
            await _local.deleteHighlight(r.id);
          }
          continue;
        }
        if (!localById.containsKey(r.id)) {
          await _local.saveHighlight(r);
        }
      }

      // Backfill local highlights missing on the remote. Highlights of a
      // soft-deleted or local-only item stay local so no child rows are
      // pushed for an item that never leaves the device.
      var pushed = 0;
      final localItems = {for (final e in await _local.loadItems()) e.id: e};
      for (final h in localRows) {
        final parent = localItems[h.itemId];
        if (parent == null || parent.isDeleted || isLocalOnly(parent)) continue;
        if (!remoteIds.contains(h.id)) {
          await remote.upsertHighlight(h);
          pushed++;
        }
      }
      lastError = null;
      return pushed;
    } catch (e) {
      lastError = e;
      return 0;
    }
  }

  /// Adds an attachment to an item. When signed in and the backend supports
  /// binary upload, the bytes are uploaded to the Storage bucket and the
  /// metadata row is upserted remotely; otherwise a local-only placeholder
  /// row is kept. Failures are best-effort and never block the local save.
  Future<Attachment> addAttachment({
    required String itemId,
    required String fileName,
    required List<int> bytes,
    String? mimeType,
    int? sizeBytes,
    String? userId,
    String? localFilePath,
    String? attachmentId,
  }) async {
    final id = attachmentId ?? const Uuid().v4();
    final now = DateTime.now().toUtc();
    final uid = userId ?? 'local-user';
    final kind = AttachmentPaths.kindFromMime(mimeType);

    String storagePath = localFilePath == null
        ? AttachmentPaths.localPath(id)
        : AttachmentPaths.localFileUri(localFilePath);
    var uploaded = false;
    final remote = _remote;
    if (remote != null) {
      try {
        final path = AttachmentPaths.buildStoragePath(
          userId: uid,
          itemId: itemId,
          attachmentId: id,
          fileName: fileName,
        );
        final result = await remote.uploadAttachmentBytes(
          storagePath: path,
          bytes: bytes,
          mimeType: mimeType,
        );
        if (result != null) {
          storagePath = result;
          uploaded = true;
        }
      } catch (e) {
        lastError = e;
      }
    }

    final attachment = Attachment(
      id: id,
      userId: uid,
      itemId: itemId,
      kind: kind,
      storagePath: storagePath,
      fileName: fileName,
      mimeType: mimeType,
      sizeBytes: sizeBytes ?? bytes.length,
      createdAt: now,
    );
    await _local.saveAttachment(attachment);
    if (uploaded) {
      await _runRemote(() => remote!.upsertAttachment(attachment));
      if (localFilePath != null) {
        try {
          final copiedFile = File(localFilePath);
          if (await copiedFile.exists()) await copiedFile.delete();
        } catch (_) {
          // The bytes are already remote; a leftover local cache file does
          // not block attachment creation.
        }
      }
    }
    return attachment;
  }

  /// Retries uploading bytes for an attachment whose import-time upload
  /// failed or was interrupted. The local file is retained until its bytes
  /// have been uploaded and the local metadata row points at Storage.
  ///
  /// When [syncMetadata] is false, only the binary upload and local row
  /// update are performed; [syncAttachments] performs metadata reconciliation
  /// in one pass and counts the resulting push.
  Future<AttachmentUploadResult> uploadLocalAttachment(
    Attachment attachment, {
    String? userId,
    bool syncMetadata = true,
  }) async {
    if (attachment.isUploaded) {
      return AttachmentUploadResult.alreadyUploaded(attachment);
    }
    if (!attachment.hasLocalFile) {
      return AttachmentUploadResult.noLocalBytes();
    }

    final remote = _remote;
    if (remote == null) {
      return AttachmentUploadResult.remoteUnavailable();
    }

    final localPath = attachment.localFilePath;
    if (localPath == null) {
      return AttachmentUploadResult.noLocalBytes();
    }
    final file = File(localPath);
    if (!await file.exists()) {
      return AttachmentUploadResult.missingLocalFile();
    }

    List<int> bytes;
    try {
      bytes = await file.readAsBytes();
    } catch (e) {
      lastError = e;
      return AttachmentUploadResult.unreadableLocalFile(e);
    }

    final uid = userId ?? attachment.userId;
    final storagePath = AttachmentPaths.buildStoragePath(
      userId: uid,
      itemId: attachment.itemId,
      attachmentId: attachment.id,
      fileName: attachment.fileName ?? 'attachment',
    );

    String? uploadedPath;
    try {
      uploadedPath = await remote.uploadAttachmentBytes(
        storagePath: storagePath,
        bytes: bytes,
        mimeType: attachment.mimeType,
      );
    } catch (e) {
      lastError = e;
      return AttachmentUploadResult.failed(e);
    }
    if (uploadedPath == null || uploadedPath.trim().isEmpty) {
      return AttachmentUploadResult.remoteUnavailable();
    }

    final updated = attachment.copyWith(
      storagePath: uploadedPath,
      sizeBytes: attachment.sizeBytes ?? bytes.length,
    );
    try {
      await _local.saveAttachment(updated);
    } catch (e) {
      lastError = e;
      return AttachmentUploadResult.failed(e);
    }

    if (syncMetadata) {
      await _runRemote(() => remote.upsertAttachment(updated));
    }

    try {
      if (await file.exists()) await file.delete();
    } catch (_) {
      // The bytes are already in Storage and the metadata row is updated;
      // an orphaned cache file can be cleaned up later.
    }
    return AttachmentUploadResult.uploaded(updated);
  }

  /// Active attachments for an item, newest first.
  Future<List<Attachment>> listAttachments(String itemId) =>
      _local.loadAttachments(itemId);

  /// Resolves a readable URL for an uploaded attachment. Local file URIs are
  /// handled directly by the UI opener; metadata-only placeholders return
  /// null because their bytes were never persisted.
  Future<Uri?> resolveAttachmentDownloadUri(Attachment attachment) async {
    if (!attachment.isUploaded) return null;
    try {
      final url = await _remote?.createAttachmentSignedUrl(
        attachment.storagePath,
      );
      if (url == null || url.trim().isEmpty) return null;
      final uri = Uri.tryParse(url);
      if (uri == null || !uri.hasScheme || !uri.host.isNotEmpty) {
        return null;
      }
      return uri;
    } catch (_) {
      return null;
    }
  }

  /// Hard-deletes the attachment locally and soft-deletes it on the remote.
  /// App-managed local files are removed best-effort after their metadata row
  /// is deleted.
  Future<void> deleteAttachment(String id) async {
    Attachment? localAttachment;
    for (final attachment in await _local.loadAllAttachments()) {
      if (attachment.id == id) {
        localAttachment = attachment;
        break;
      }
    }

    await _local.deleteAttachment(id);

    final localPath = localAttachment?.localFilePath;
    if (localPath != null) {
      try {
        final file = File(localPath);
        if (await file.exists()) await file.delete();
      } catch (_) {
        // Metadata deletion is authoritative; an orphaned file can be
        // cleaned up later without blocking the user's delete action.
      }
    }

    await _runRemote(() => _remote!.deleteAttachment(id));
  }

  /// Reconciles attachments with the remote `attachments` table: remote-only
  /// active rows are merged into local, remote soft-deleted rows are removed
  /// locally, and successfully uploaded local-only rows are pushed up.
  /// Local-only placeholder rows (`local://`) are not backfilled because their
  /// bytes were never uploaded. Idempotent by attachment id; best-effort.
  Future<int> syncAttachments() async {
    final remote = _remote;
    if (remote == null) return 0;
    try {
      final remoteRows = await remote.fetchAttachments();
      final localRows = await _local.loadAllAttachments();
      final localById = {for (final a in localRows) a.id: a};
      final remoteIds = remoteRows.map((e) => e.id).toSet();

      for (final r in remoteRows) {
        if (r.deletedAt != null) {
          if (localById.containsKey(r.id)) {
            await _local.deleteAttachment(r.id);
          }
          continue;
        }
        if (!localById.containsKey(r.id)) {
          await _local.saveAttachment(r);
        }
      }

      // Attachments of a soft-deleted or local-only item stay local; only
      // uploaded rows for a synced parent are backfilled to the remote.
      var pushed = 0;
      Object? firstUploadError;
      final localItems = {for (final e in await _local.loadItems()) e.id: e};
      for (final initial in localRows) {
        var a = initial;
        final parent = localItems[a.itemId];
        if (parent == null || parent.isDeleted || isLocalOnly(parent)) continue;

        // Import-time upload failures leave a readable file:// row. Retry the
        // binary upload before reconciling its metadata; missing files and
        // upload failures stay local and are retried on the next sync.
        if (a.hasLocalFile) {
          final upload = await uploadLocalAttachment(
            a,
            userId: parent.userId,
            syncMetadata: false,
          );
          if (upload.attachment != null) {
            a = upload.attachment!;
          } else if (upload.error != null && firstUploadError == null) {
            firstUploadError = upload.error;
          }
        }

        if (!remoteIds.contains(a.id) && a.isUploaded) {
          await remote.upsertAttachment(a);
          pushed++;
        }
      }
      lastError = firstUploadError;
      return pushed;
    } catch (e) {
      lastError = e;
      return 0;
    }
  }

  /// True when the item was captured local-only and must stay on-device.
  static bool isLocalOnly(ClipItem item) => item.metadata['localOnly'] == true;

  /// Client-only retry state for a soft-delete tombstone whose remote write
  /// failed. Absent values are treated as pending to heal rows from older
  /// builds that did not persist the result of the initial tombstone call.
  static const String deleteSyncPendingMetadataKey = 'deleteSyncPending';

  bool _tombstoneNeedsRetry(ClipItem item) {
    if (!item.isDeleted || isLocalOnly(item)) return false;
    return item.metadata[deleteSyncPendingMetadataKey] != false;
  }

  /// Retries persisted local tombstones before pulling the deletion feed.
  /// Successful pushes clear the marker; failures stay pending for the next
  /// sync. Remote tombstone writes are idempotent.
  Future<void> _syncPendingTombstones() async {
    final remote = _remote;
    if (remote == null) return;
    final rows = await _local.loadItems();
    for (final item in rows) {
      if (!_tombstoneNeedsRetry(item)) continue;
      await _pushTombstone(item);
    }
  }

  Future<void> _pushTombstone(ClipItem item) async {
    final remote = _remote;
    if (remote == null || isLocalOnly(item)) return;
    if (!_tombstonesInFlight.add(item.id)) return;
    try {
      await remote.tombstone(item.id);
      if (item.metadata[deleteSyncPendingMetadataKey] != false) {
        await _local.upsert(
          item.copyWith(
            metadata: {...item.metadata, deleteSyncPendingMetadataKey: false},
          ),
        );
      }
      lastError = null;
    } catch (e) {
      lastError = e;
    } finally {
      _tombstonesInFlight.remove(item.id);
    }
  }

  /// Semantic search via the `match_items` RPC. Returns an empty list when
  /// offline, unsigned in, or the RPC fails; keyword search still works.
  Future<List<SemanticMatch>> semanticSearch({
    required List<double> queryEmbedding,
    int matchCount = 20,
    double minSimilarity = 0.35,
  }) async {
    final remote = _remote;
    if (remote == null) return const [];
    try {
      final matches = await remote.semanticSearch(
        queryEmbedding: queryEmbedding,
        matchCount: matchCount,
        minSimilarity: minSimilarity,
      );
      lastError = null;
      return matches;
    } catch (e) {
      lastError = e;
      return const [];
    }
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

  /// Merges keyword hits with semantic hits: keyword matches keep their
  /// order; semantic-only items are appended sorted by similarity descending.
  /// Duplicates and ids not present in the cache are dropped.
  static List<ClipItem> mergeSearchResults(
    List<ClipItem> keyword,
    List<SemanticMatch> semantic,
    List<ClipItem> cache,
  ) {
    final byId = {for (final e in cache) e.id: e};
    final seen = <String>{};
    final result = <ClipItem>[];
    for (final item in keyword) {
      if (seen.add(item.id)) result.add(item);
    }
    // Dedupe semantic hits by itemId, keeping the highest similarity.
    final best = <String, SemanticMatch>{};
    for (final m in semantic) {
      final existing = best[m.itemId];
      if (existing == null || m.similarity > existing.similarity) {
        best[m.itemId] = m;
      }
    }
    final semanticOnly =
        best.values
            .where(
              (m) => !seen.contains(m.itemId) && byId.containsKey(m.itemId),
            )
            .toList()
          ..sort((a, b) => b.similarity.compareTo(a.similarity));
    for (final m in semanticOnly) {
      result.add(byId[m.itemId]!);
      seen.add(m.itemId);
    }
    return result;
  }

  /// Local full-text search via the SQLite FTS5 index. Returns items in FTS
  /// rank order; falls back to the in-memory keyword scan when FTS is
  /// unavailable or returns nothing.
  Future<List<ClipItem>> searchLocal(String query) async {
    final q = query.trim();
    if (q.isEmpty) return _local.loadItems();
    final ids = await _local.searchFts(q);
    if (ids.isNotEmpty) {
      final byId = <String, ClipItem>{};
      for (final id in ids) {
        final item = await _local.getItemById(id);
        if (item != null) byId[item.id] = item;
      }
      final ordered = ids.map((id) => byId[id]).whereType<ClipItem>().toList();
      if (ordered.isNotEmpty) return ordered;
    }
    final all = await _local.loadItems();
    return search(all, q);
  }

  /// Merges FTS-ranked hits ahead of plain keyword hits, deduping by id.
  static List<ClipItem> mergeFtsResults(
    List<ClipItem> fts,
    List<ClipItem> keyword,
  ) {
    final seen = <String>{};
    final result = <ClipItem>[];
    for (final item in fts) {
      if (seen.add(item.id)) result.add(item);
    }
    for (final item in keyword) {
      if (seen.add(item.id)) result.add(item);
    }
    return result;
  }

  /// Client-side keyword search over cached items (title, excerpt, content,
  /// tags, category path). Whitespace-separated tokens are AND-matched at the
  /// row level: every token must appear in some searchable field, mirroring
  /// the FTS5 MATCH expression's row-level AND.
  List<ClipItem> search(List<ClipItem> items, String query) {
    final q = query.trim().toLowerCase();
    if (q.isEmpty) return items;
    final tokens = q
        .split(RegExp(r'\s+'))
        .where((t) => t.isNotEmpty)
        .toList(growable: false);
    bool rowHasToken(ClipItem item, String token) => [
      item.title.toLowerCase(),
      (item.excerpt ?? '').toLowerCase(),
      (item.content ?? '').toLowerCase(),
      (item.categoryPath ?? '').toLowerCase(),
      ...item.tagIds.map((t) => t.toLowerCase()),
    ].any((field) => field.contains(token));
    return items.where((e) {
      if (e.isDeleted) return false;
      return tokens.every((t) => rowHasToken(e, t));
    }).toList();
  }
}
