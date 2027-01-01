import '../../data/models/clip_item.dart';

/// Resolves Obsidian-style wikilink targets against imported Markdown notes.
///
/// The parser intentionally keeps unresolved targets as metadata because a
/// vault import may be partial and linked notes may arrive in a later batch.
/// This resolver is offline and deterministic; it never fetches a target URL.
class WikilinkResolver {
  const WikilinkResolver();

  /// Returns updated wikilink metadata for every note whose links can be
  /// resolved differently from the persisted metadata.
  Map<String, List<Map<String, dynamic>>> resolveChanged(
    Iterable<ClipItem> items,
  ) {
    final changes = <String, List<Map<String, dynamic>>>{};
    for (final source in items) {
      final raw = source.metadata['wikilinks'];
      if (raw is! List || raw.isEmpty) continue;

      final resolved = resolveItem(source, items);
      if (!_metadataEquals(raw, resolved)) {
        changes[source.id] = resolved;
      }
    }
    return changes;
  }

  /// Resolves one source note's links against [vault].
  List<Map<String, dynamic>> resolveItem(
    ClipItem source,
    Iterable<ClipItem> vault,
  ) {
    final raw = source.metadata['wikilinks'];
    if (raw is! List) return const [];

    final candidates = _NoteCandidate.buildAll(vault);
    return raw.whereType<Map>().map((link) {
      final result = Map<String, dynamic>.from(link);
      final target = result['target']?.toString().trim() ?? '';

      if (target.isEmpty) {
        result['resolutionStatus'] = 'unresolved';
        result.remove('resolvedItemId');
        result.remove('resolvedSourcePath');
        result.remove('candidateItemIds');
        return result;
      }

      final matches = _match(target, candidates);
      if (matches.length == 1) {
        final candidate = matches.single;
        result['resolutionStatus'] = 'resolved';
        result['resolvedItemId'] = candidate.item.id;
        result['resolvedSourcePath'] = candidate.sourcePath;
        result.remove('candidateItemIds');
      } else if (matches.length > 1) {
        result['resolutionStatus'] = 'ambiguous';
        result['candidateItemIds'] =
            matches.map((candidate) => candidate.item.id).toList();
        result.remove('resolvedItemId');
        result.remove('resolvedSourcePath');
      } else {
        result['resolutionStatus'] = 'unresolved';
        result.remove('resolvedItemId');
        result.remove('resolvedSourcePath');
        result.remove('candidateItemIds');
      }

      return result;
    }).toList();
  }

  List<_NoteCandidate> _match(
    String target,
    List<_NoteCandidate> candidates,
  ) {
    final targetPath = _normalizePath(target);
    final targetWithoutExtension = _stripNoteExtension(targetPath);
    final targetBase = _basename(targetWithoutExtension).toLowerCase();
    final targetHasDirectory = targetWithoutExtension.contains('/');

    final scored = <_ScoredCandidate>[];
    for (final candidate in candidates) {
      var score = 0;

      if (targetHasDirectory) {
        if (candidate.pathKey == targetWithoutExtension) {
          score = 100;
        } else if (candidate.pathKey.endsWith('/$targetWithoutExtension')) {
          score = 95;
        }
      } else if (candidate.basenameKey == targetBase) {
        score = 80;
      }

      // Obsidian also allows a note title to be used as a link target. Only
      // local Markdown notes are eligible so a bookmark titled "Other Note"
      // does not masquerade as a vault file.
      if (candidate.titleKey != null && candidate.titleKey == targetBase) {
        score = score == 0 ? 60 : score + 1;
      }

      if (score > 0) {
        scored.add(_ScoredCandidate(candidate, score));
      }
    }

    if (scored.isEmpty) return const [];

    scored.sort((a, b) => b.score.compareTo(a.score));
    final bestScore = scored.first.score;
    return scored
        .where((entry) => entry.score == bestScore)
        .map((entry) => entry.candidate)
        .toList();
  }

  /// Normalizes a vault-relative wikilink target for path/basename matching.
  static String normalizePath(String input) => _normalizePath(input);

  static String _normalizePath(String input) {
    var path = input.trim().replaceAll('\\', '/');
    if (path.startsWith('./')) path = path.substring(2);

    try {
      path = Uri.decodeComponent(path);
    } on ArgumentError {
      // Keep the raw path if it contains an invalid percent encoding.
    }

    final segments = <String>[];
    for (final segment in path.split('/')) {
      if (segment.isEmpty || segment == '.') continue;
      if (segment == '..' &&
          segments.isNotEmpty &&
          segments.last != '..') {
        segments.removeLast();
      } else {
        segments.add(segment);
      }
    }
    return segments.join('/');
  }

  /// Removes a supported Markdown note extension from a target path.
  static String stripNoteExtension(String path) =>
      _stripNoteExtension(path);

  static String _stripNoteExtension(String path) {
    final lower = path.toLowerCase();
    if (lower.endsWith('.markdown')) {
      return path.substring(0, path.length - '.markdown'.length);
    }
    if (lower.endsWith('.md')) {
      return path.substring(0, path.length - '.md'.length);
    }
    return path;
  }

  static String _basename(String path) {
    final normalized = path.replaceAll('\\', '/');
    final index = normalized.lastIndexOf('/');
    return index < 0 ? normalized : normalized.substring(index + 1);
  }

  static bool _metadataEquals(Object? left, Object? right) {
    if (identical(left, right)) return true;
    if (left is Map && right is Map) {
      if (left.length != right.length) return false;
      for (final key in left.keys) {
        if (!right.containsKey(key) ||
            !_metadataEquals(left[key], right[key])) {
          return false;
        }
      }
      return true;
    }
    if (left is List && right is List) {
      if (left.length != right.length) return false;
      for (var i = 0; i < left.length; i++) {
        if (!_metadataEquals(left[i], right[i])) return false;
      }
      return true;
    }
    return left == right;
  }
}

class _NoteCandidate {
  const _NoteCandidate({
    required this.item,
    required this.sourcePath,
    required this.pathKey,
    required this.basenameKey,
    this.titleKey,
  });

  final ClipItem item;
  final String sourcePath;
  final String pathKey;
  final String basenameKey;
  final String? titleKey;

  static List<_NoteCandidate> buildAll(Iterable<ClipItem> items) {
    final result = <_NoteCandidate>[];
    for (final item in items) {
      final sourcePath = item.metadata['sourcePath']?.toString();
      if (sourcePath == null || sourcePath.trim().isEmpty) continue;
      if (item.metadata['sourceFormat'] != 'markdown-note') continue;

      final normalized = WikilinkResolver._normalizePath(sourcePath);
      final withoutExtension = WikilinkResolver._stripNoteExtension(normalized);
      final title = item.title.trim();
      final titleKey = title.isNotEmpty && !title.startsWith('http')
          ? title.toLowerCase()
          : null;

      result.add(_NoteCandidate(
        item: item,
        sourcePath: sourcePath,
        pathKey: withoutExtension.toLowerCase(),
        basenameKey: WikilinkResolver._basename(withoutExtension).toLowerCase(),
        titleKey: titleKey,
      ));
    }
    return result;
  }
}

class _ScoredCandidate {
  const _ScoredCandidate(this.candidate, this.score);

  final _NoteCandidate candidate;
  final int score;
}
