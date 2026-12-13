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

/// Pure reconciliation for name-based link sync (tags / collections).
///
/// Given desired names and existing remote rows (each with `id` and `name`),
/// returns the names that are missing remotely and the name→id map for rows
/// already present. The caller inserts the missing rows, merges the returned
/// ids into the map, then writes link rows.
class NameReconciliation {
  const NameReconciliation({required this.missing, required this.nameToId});

  /// Desired names not yet present remotely (trimmed, de-duplicated).
  final List<String> missing;

  /// Existing remote name → id map.
  final Map<String, String> nameToId;
}

NameReconciliation reconcileNames(
  List<String> desiredNames,
  List<Map<String, dynamic>> existing,
) {
  final nameToId = <String, String>{};
  for (final row in existing) {
    final name = row['name']?.toString().trim();
    final id = row['id']?.toString();
    if (name != null && name.isNotEmpty && id != null && id.isNotEmpty) {
      nameToId[name] = id;
    }
  }

  final missing = <String>[];
  final seen = <String>{};
  for (final raw in desiredNames) {
    final name = raw.trim();
    if (name.isEmpty || seen.contains(name)) continue;
    seen.add(name);
    if (!nameToId.containsKey(name)) missing.add(name);
  }
  return NameReconciliation(missing: missing, nameToId: nameToId);
}
