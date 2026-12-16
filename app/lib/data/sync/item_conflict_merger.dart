import '../models/clip_item.dart';

/// Result of merging a local item with a remote item during a pull.
class MergeResult {
  const MergeResult({
    required this.merged,
    required this.conflictFields,
    required this.localWon,
  });

  /// The item to store locally (and possibly push back to the remote).
  final ClipItem merged;

  /// Fields where both sides differed and a winner was chosen by timestamp.
  final List<String> conflictFields;

  /// True when the merged item differs from the remote and should be pushed
  /// back up. False when the remote version fully wins.
  final bool localWon;
}

/// Field-level last-write-wins merge used when pulling remote items into the
/// local cache. Pure logic, no I/O.
///
/// - Scalar editable fields take the value from the side with the later
///   `updatedAt`; a null value on the newer side falls back to the non-null
///   value on the older side so a blank edit does not wipe content.
/// - Tags and collections are unioned (local first, remote-only appended),
///   deduplicated and order-preserving.
/// - A remote tombstone is applied unless the local item was edited after the
///   deletion, in which case the local version survives and is re-pushed.
///
/// This is LWW field merge, not full 3-way merge; true 3-way needs a stored
/// base snapshot (tracked in a later iteration).
class ItemConflictMerger {
  const ItemConflictMerger._();

  static MergeResult merge({
    required ClipItem local,
    required ClipItem remote,
  }) {
    final conflictFields = <String>[];
    var localWon = false;

    // Tombstone handling.
    if (remote.deletedAt != null) {
      if (local.updatedAt.isAfter(remote.deletedAt!)) {
        // Local edited after the deletion: keep local and re-push.
        return MergeResult(
          merged: local,
          conflictFields: const ['deleted_at'],
          localWon: true,
        );
      }
      // Remote deletion wins.
      return MergeResult(
        merged: remote,
        conflictFields: const ['deleted_at'],
        localWon: false,
      );
    }

    T? pick<T>(String field, T? localValue, T? remoteValue) {
      if (localValue == remoteValue) return localValue;
      conflictFields.add(field);
      final localNewer = local.updatedAt.isAfter(remote.updatedAt);
      final winner = localNewer ? localValue : remoteValue;
      final loser = localNewer ? remoteValue : localValue;
      if (winner != null) {
        if (localNewer) localWon = true;
        return winner;
      }
      // Newer side is null: fall back to the older non-null value.
      if (loser != null) {
        if (!localNewer) localWon = true;
        return loser;
      }
      return null;
    }

    final tags = _union(local.tagIds, remote.tagIds);
    final collections = _union(local.collectionIds, remote.collectionIds);
    if (local.tagIds.any((t) => !remote.tagIds.contains(t))) localWon = true;
    if (local.collectionIds.any((c) => !remote.collectionIds.contains(c))) {
      localWon = true;
    }

    final merged = ClipItem(
      id: remote.id,
      userId: remote.userId,
      canonicalUrl: remote.canonicalUrl,
      url: remote.url,
      contentHash: remote.contentHash,
      title: pick<String>('title', local.title, remote.title) ?? remote.title,
      siteName: pick<String>('site_name', local.siteName, remote.siteName),
      siteFavicon: remote.siteFavicon,
      author: pick<String>('author', local.author, remote.author),
      publishedAt: remote.publishedAt,
      clippedAt: remote.clippedAt,
      content: pick<String>('content', local.content, remote.content),
      excerpt: pick<String>('excerpt', local.excerpt, remote.excerpt),
      categoryPath:
          pick<String>('category_path', local.categoryPath, remote.categoryPath),
      language: pick<String>('language', local.language, remote.language),
      wordCount: pick<int>('word_count', local.wordCount, remote.wordCount),
      readingMinutes:
          pick<int>('reading_minutes', local.readingMinutes, remote.readingMinutes),
      metadata: remote.metadata,
      revision: local.revision > remote.revision ? local.revision : remote.revision,
      deviceSource: remote.deviceSource,
      deletedAt: null,
      createdAt: remote.createdAt,
      updatedAt: local.updatedAt.isAfter(remote.updatedAt)
          ? local.updatedAt
          : remote.updatedAt,
      tagIds: tags,
      collectionIds: collections,
    );

    return MergeResult(
      merged: merged,
      conflictFields: conflictFields,
      localWon: localWon,
    );
  }

  /// True 3-way merge against a stored base snapshot (the last known common
  /// version). Field rules:
  /// - local unchanged since base → take remote value (remote changed);
  /// - remote unchanged since base → take local value (local changed);
  /// - both changed to the same value → take it, no conflict;
  /// - both changed differently → conflict recorded, newer timestamp wins
  ///   (LWW) as a deterministic fallback; the field is listed in
  ///   [MergeResult.conflictFields] for later user resolution.
  ///
  /// Tags/collections are unioned as in [merge]. A remote tombstone is
  /// applied unless the local item changed since the base, in which case the
  /// local version survives and is re-pushed.
  static MergeResult mergeThreeWay({
    required ClipItem base,
    required ClipItem local,
    required ClipItem remote,
  }) {
    final conflictFields = <String>[];
    var localWon = false;

    // Tombstone handling.
    if (remote.deletedAt != null) {
      if (_changedSinceBase(base, local)) {
        // Local edited after the base: keep local and re-push.
        return MergeResult(
          merged: local,
          conflictFields: const ['deleted_at'],
          localWon: true,
        );
      }
      // Remote deletion wins.
      return MergeResult(
        merged: remote,
        conflictFields: const ['deleted_at'],
        localWon: false,
      );
    }

    T? pick<T>(String field, T? baseValue, T? localValue, T? remoteValue) {
      final localChanged = localValue != baseValue;
      final remoteChanged = remoteValue != baseValue;
      if (!localChanged && !remoteChanged) return baseValue;
      if (localChanged && !remoteChanged) {
        if (localValue != null) localWon = true;
        return localValue;
      }
      if (!localChanged && remoteChanged) {
        return remoteValue;
      }
      // Both sides changed.
      if (localValue == remoteValue) return localValue;
      conflictFields.add(field);
      final localNewer = local.updatedAt.isAfter(remote.updatedAt);
      final winner = localNewer ? localValue : remoteValue;
      if (winner != null && localNewer) localWon = true;
      return winner;
    }

    final tags = _union(local.tagIds, remote.tagIds);
    final collections = _union(local.collectionIds, remote.collectionIds);
    if (local.tagIds.any((t) => !remote.tagIds.contains(t))) localWon = true;
    if (local.collectionIds.any((c) => !remote.collectionIds.contains(c))) {
      localWon = true;
    }

    final merged = ClipItem(
      id: remote.id,
      userId: remote.userId,
      canonicalUrl: remote.canonicalUrl,
      url: remote.url,
      contentHash: remote.contentHash,
      title: pick<String>('title', base.title, local.title, remote.title) ??
          remote.title,
      siteName: pick<String>(
          'site_name', base.siteName, local.siteName, remote.siteName),
      siteFavicon: remote.siteFavicon,
      author: pick<String>('author', base.author, local.author, remote.author),
      publishedAt: remote.publishedAt,
      clippedAt: remote.clippedAt,
      content: pick<String>(
          'content', base.content, local.content, remote.content),
      excerpt: pick<String>(
          'excerpt', base.excerpt, local.excerpt, remote.excerpt),
      categoryPath: pick<String>(
          'category_path', base.categoryPath, local.categoryPath, remote.categoryPath),
      language: pick<String>(
          'language', base.language, local.language, remote.language),
      wordCount: pick<int>(
          'word_count', base.wordCount, local.wordCount, remote.wordCount),
      readingMinutes: pick<int>('reading_minutes', base.readingMinutes,
          local.readingMinutes, remote.readingMinutes),
      metadata: remote.metadata,
      revision: local.revision > remote.revision ? local.revision : remote.revision,
      deviceSource: remote.deviceSource,
      deletedAt: null,
      createdAt: remote.createdAt,
      updatedAt: local.updatedAt.isAfter(remote.updatedAt)
          ? local.updatedAt
          : remote.updatedAt,
      tagIds: tags,
      collectionIds: collections,
    );

    return MergeResult(
      merged: merged,
      conflictFields: conflictFields,
      localWon: localWon,
    );
  }

  /// Whether the local item differs from the base snapshot in any editable
  /// field (used for tombstone decisions).
  static bool _changedSinceBase(ClipItem base, ClipItem local) {
    return base.title != local.title ||
        base.content != local.content ||
        base.excerpt != local.excerpt ||
        base.categoryPath != local.categoryPath ||
        base.author != local.author ||
        base.siteName != local.siteName ||
        base.language != local.language ||
        base.wordCount != local.wordCount ||
        base.readingMinutes != local.readingMinutes ||
        !_sameList(base.tagIds, local.tagIds) ||
        !_sameList(base.collectionIds, local.collectionIds);
  }

  static bool _sameList(List<String> a, List<String> b) =>
      a.length == b.length && a.every((e) => b.contains(e));

  /// Union of two name lists: local first, then remote-only, deduped.
  static List<String> _union(List<String> local, List<String> remote) {
    final seen = <String>{};
    final out = <String>[];
    for (final e in [...local, ...remote]) {
      if (seen.add(e)) out.add(e);
    }
    return out;
  }
}
