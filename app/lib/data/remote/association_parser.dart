/// Pure helpers that flatten PostgREST embedded join rows into plain lists.
///
/// PostgREST returns association links as nested maps, e.g.
/// `item_tags: [{ tag_id: '...', tags: { name: 'AI' } }]`. The local [ClipItem]
/// model stores tag / collection names directly, so these helpers extract the
/// readable names before `ClipItem.fromRow` parses the row.
class AssociationCodec {
  const AssociationCodec._();

  /// Reads `name` from an embedded parent relation.
  ///
  /// [links] is the raw embedded list; [parentKey] is the embedded relation
  /// key on the link row (e.g. `tags` or `collections`).
  static List<String> namesFromLinks(
    List<dynamic>? links,
    String parentKey,
  ) {
    if (links == null) return const [];
    final names = <String>[];
    for (final link in links) {
      if (link is! Map) continue;
      final parent = link[parentKey];
      final name = parent is Map ? parent['name'] : null;
      if (name != null && name.toString().trim().isNotEmpty) {
        names.add(name.toString().trim());
      }
    }
    return names;
  }

  /// Reads a scalar foreign-key column from embedded link rows.
  static List<String> idsFromLinks(List<dynamic>? links, String column) {
    if (links == null) return const [];
    final ids = <String>[];
    for (final link in links) {
      if (link is! Map) continue;
      final value = link[column];
      if (value != null && value.toString().isNotEmpty) {
        ids.add(value.toString());
      }
    }
    return ids;
  }
}
