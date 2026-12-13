class Tag {
  const Tag({
    required this.id,
    required this.userId,
    required this.name,
    this.color,
    this.isAuto = false,
    this.deletedAt,
  });

  final String id;
  final String userId;
  final String name;
  final String? color;
  final bool isAuto;
  final DateTime? deletedAt;

  factory Tag.fromRow(Map<String, dynamic> row) => Tag(
        id: row['id'] as String,
        userId: row['user_id'] as String,
        name: row['name'] as String,
        color: row['color'] as String?,
        isAuto: (row['is_auto'] as bool?) ?? false,
        deletedAt: DateTime.tryParse('${row['deleted_at']}'),
      );

  Map<String, dynamic> toRow() => {
        'id': id,
        'user_id': userId,
        'name': name,
        'color': color,
        'is_auto': isAuto,
        'deleted_at': deletedAt?.toIso8601String(),
      };
}
