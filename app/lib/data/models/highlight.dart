class Highlight {
  const Highlight({
    required this.id,
    required this.userId,
    required this.itemId,
    required this.quote,
    this.context,
    this.position,
    this.color,
  });

  final String id;
  final String userId;
  final String itemId;
  final String quote;
  final String? context;
  final Map<String, dynamic>? position;
  final String? color;

  factory Highlight.fromRow(Map<String, dynamic> row) => Highlight(
        id: row['id'] as String,
        userId: row['user_id'] as String,
        itemId: row['item_id'] as String,
        quote: row['quote'] as String,
        context: row['context'] as String?,
        position: (row['position'] as Map?)?.cast<String, dynamic>(),
        color: row['color'] as String?,
      );
}
