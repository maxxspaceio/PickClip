class Collection {
  const Collection({
    required this.id,
    required this.userId,
    required this.name,
    this.parentId,
    this.path,
    this.sortOrder = 0,
    this.deletedAt,
  });

  final String id;
  final String userId;
  final String name;
  final String? parentId;
  final String? path;
  final int sortOrder;
  final DateTime? deletedAt;

  factory Collection.fromRow(Map<String, dynamic> row) => Collection(
        id: row['id'] as String,
        userId: row['user_id'] as String,
        name: row['name'] as String,
        parentId: row['parent_id'] as String?,
        path: row['path'] as String?,
        sortOrder: (row['sort_order'] as num?)?.toInt() ?? 0,
        deletedAt: DateTime.tryParse('${row['deleted_at']}'),
      );

  Map<String, dynamic> toRow() => {
        'id': id,
        'user_id': userId,
        'name': name,
        'parent_id': parentId,
        'path': path,
        'sort_order': sortOrder,
        'deleted_at': deletedAt?.toIso8601String(),
      };
}
