/// A quoted highlight on an item. Mirrors the Supabase `highlights` table
/// (see supabase/migrations/0001_init.sql). `quote` is the selected text;
/// `context` is an optional surrounding snippet; `position` stores an
/// optional paragraph/offset marker for jumping back.
class Highlight {
  const Highlight({
    required this.id,
    required this.userId,
    required this.itemId,
    required this.quote,
    this.context,
    this.position,
    this.color,
    this.createdAt,
    this.updatedAt,
    this.deletedAt,
  });

  final String id;
  final String userId;
  final String itemId;
  final String quote;
  final String? context;
  final Map<String, dynamic>? position;
  final String? color;
  final DateTime? createdAt;
  final DateTime? updatedAt;
  final DateTime? deletedAt;

  /// 1-based occurrence of [quote] inside the body when the same text repeats;
  /// null means the first occurrence. Stored in [position] so it survives
  /// local storage and sync without a schema change.
  int? get occurrence {
    final value = position?['occurrence'];
    if (value is int) return value;
    if (value is num) return value.toInt();
    return null;
  }

  factory Highlight.fromRow(Map<String, dynamic> row) => Highlight(
        id: row['id'] as String,
        userId: row['user_id'] as String? ?? 'local-user',
        itemId: row['item_id'] as String,
        quote: row['quote'] as String,
        context: row['context'] as String?,
        position: (row['position'] as Map?)?.cast<String, dynamic>(),
        color: row['color'] as String?,
        createdAt: DateTime.tryParse(row['created_at'] as String? ?? ''),
        updatedAt: DateTime.tryParse(row['updated_at'] as String? ?? ''),
        deletedAt: DateTime.tryParse(row['deleted_at'] as String? ?? ''),
      );

  Map<String, dynamic> toRow() {
    return {
      'id': id,
      'user_id': userId,
      'item_id': itemId,
      'quote': quote,
      'context': context,
      'position': position,
      'color': color,
      'created_at': (createdAt ?? DateTime.now().toUtc()).toIso8601String(),
      'updated_at': (updatedAt ?? DateTime.now().toUtc()).toIso8601String(),
      'deleted_at': deletedAt?.toIso8601String(),
    };
  }

  Highlight copyWith({
    String? quote,
    String? context,
    Map<String, dynamic>? position,
    String? color,
    DateTime? updatedAt,
    DateTime? deletedAt,
  }) {
    return Highlight(
      id: id,
      userId: userId,
      itemId: itemId,
      quote: quote ?? this.quote,
      context: context ?? this.context,
      position: position ?? this.position,
      color: color ?? this.color,
      createdAt: createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
      deletedAt: deletedAt ?? this.deletedAt,
    );
  }
}
