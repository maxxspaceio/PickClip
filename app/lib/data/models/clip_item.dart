/// A clipped web page / article / thread / video. Mirrors the Supabase
/// `items` table (see supabase/migrations/0001_init.sql).
class ClipItem {
  const ClipItem({
    required this.id,
    required this.userId,
    required this.canonicalUrl,
    required this.url,
    this.contentHash,
    required this.title,
    this.siteName,
    this.siteFavicon,
    this.author,
    this.publishedAt,
    required this.clippedAt,
    this.content,
    this.excerpt,
    this.categoryPath,
    this.language,
    this.wordCount,
    this.readingMinutes,
    this.metadata = const {},
    this.revision = 1,
    this.deviceSource,
    this.deletedAt,
    required this.createdAt,
    required this.updatedAt,
    this.tagIds = const [],
    this.collectionIds = const [],
  });

  final String id;
  final String userId;
  final String canonicalUrl;
  final String url;
  final String? contentHash;
  final String title;
  final String? siteName;
  final String? siteFavicon;
  final String? author;
  final DateTime? publishedAt;
  final DateTime clippedAt;
  final String? content;
  final String? excerpt;
  final String? categoryPath;
  final String? language;
  final int? wordCount;
  final int? readingMinutes;
  final Map<String, dynamic> metadata;
  final int revision;
  final String? deviceSource;
  final DateTime? deletedAt;
  final DateTime createdAt;
  final DateTime updatedAt;
  final List<String> tagIds;
  final List<String> collectionIds;

  bool get isDeleted => deletedAt != null;

  /// True while AI summary / tags and embedding are still being produced.
  bool get enrichmentPending => metadata['enrichmentPending'] == true;

  /// True when background enrichment failed; the clip stays in the library.
  bool get enrichmentFailed => metadata['enrichmentError'] == true;

  /// Short persisted reason for the last enrichment failure; empty when the
  /// item has no retained failure detail. Survives a reload so the reader can
  /// show why background processing failed without an in-memory queue record.
  String get enrichmentErrorDetail {
    final value = metadata['enrichmentErrorDetail'];
    return value == null ? '' : value.toString().trim();
  }

  /// True while the standalone vectorization job is queued or running. The
  /// marker survives an app restart so the pending embedding can be requeued
  /// on the next load, mirroring the enrichment pending marker.
  bool get embeddingPending => metadata['embeddingPending'] == true;

  /// Short persisted reason for the last vectorization (embedding) failure;
  /// empty when embedding succeeded or has not run. Kept separate from
  /// [enrichmentErrorDetail] so a vectorization failure does not mark the
  /// AI-organized summary and tags as enrichment-failed.
  String get embeddingErrorDetail {
    final value = metadata['embeddingErrorDetail'];
    return value == null ? '' : value.toString().trim();
  }

  factory ClipItem.fromRow(Map<String, dynamic> row) {
    return ClipItem(
      id: row['id'] as String,
      userId: row['user_id'] as String,
      canonicalUrl: row['canonical_url'] as String,
      url: row['url'] as String,
      contentHash: row['content_hash'] as String?,
      title: (row['title'] as String?) ?? '',
      siteName: row['site_name'] as String?,
      siteFavicon: row['site_favicon'] as String?,
      author: row['author'] as String?,
      publishedAt: _parse(row['published_at']),
      clippedAt: _parse(row['clipped_at']) ?? DateTime.now().toUtc(),
      content: row['content'] as String?,
      excerpt: row['excerpt'] as String?,
      categoryPath: row['category_path'] as String?,
      language: row['language'] as String?,
      wordCount: row['word_count'] as int?,
      readingMinutes: row['reading_minutes'] as int?,
      metadata: (row['metadata'] as Map?)?.cast<String, dynamic>() ?? {},
      revision: (row['revision'] as num?)?.toInt() ?? 1,
      deviceSource: row['device_source'] as String?,
      deletedAt: _parse(row['deleted_at']),
      createdAt: _parse(row['created_at']) ?? DateTime.now().toUtc(),
      updatedAt: _parse(row['updated_at']) ?? DateTime.now().toUtc(),
      tagIds: _stringList(row['tags']),
      collectionIds: _stringList(row['collections']),
    );
  }

  Map<String, dynamic> toRow() {
    return {
      'id': id,
      'user_id': userId,
      'canonical_url': canonicalUrl,
      'url': url,
      'content_hash': contentHash,
      'title': title,
      'site_name': siteName,
      'site_favicon': siteFavicon,
      'author': author,
      'published_at': publishedAt?.toIso8601String(),
      'clipped_at': clippedAt.toIso8601String(),
      'content': content,
      'excerpt': excerpt,
      'category_path': categoryPath,
      'language': language,
      'word_count': wordCount,
      'reading_minutes': readingMinutes,
      'metadata': metadata,
      'revision': revision,
      'device_source': deviceSource,
      'deleted_at': deletedAt?.toIso8601String(),
      'created_at': createdAt.toIso8601String(),
      'updated_at': updatedAt.toIso8601String(),
    };
  }

  ClipItem copyWith({
    String? userId,
    String? title,
    String? content,
    String? excerpt,
    String? categoryPath,
    List<String>? tagIds,
    List<String>? collectionIds,
    Map<String, dynamic>? metadata,
    int? revision,
    DateTime? deletedAt,
    DateTime? updatedAt,
  }) {
    return ClipItem(
      id: id,
      userId: userId ?? this.userId,
      canonicalUrl: canonicalUrl,
      url: url,
      contentHash: contentHash,
      title: title ?? this.title,
      siteName: siteName,
      siteFavicon: siteFavicon,
      author: author,
      publishedAt: publishedAt,
      clippedAt: clippedAt,
      content: content ?? this.content,
      excerpt: excerpt ?? this.excerpt,
      categoryPath: categoryPath ?? this.categoryPath,
      language: language,
      wordCount: wordCount,
      readingMinutes: readingMinutes,
      metadata: metadata ?? this.metadata,
      revision: revision ?? this.revision,
      deviceSource: deviceSource,
      deletedAt: deletedAt ?? this.deletedAt,
      createdAt: createdAt,
      updatedAt: updatedAt ?? DateTime.now().toUtc(),
      tagIds: tagIds ?? this.tagIds,
      collectionIds: collectionIds ?? this.collectionIds,
    );
  }

  static DateTime? _parse(Object? value) =>
      value == null ? null : DateTime.tryParse(value.toString());

  static List<String> _stringList(Object? value) =>
      (value as List?)?.map((e) => e.toString()).toList() ?? const [];
}
