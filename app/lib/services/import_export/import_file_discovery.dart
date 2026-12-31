import 'dart:io';

/// Discovers importable files inside picked folders.
///
/// Explicitly picked files are always preserved, even when their extension is
/// not in [supportedExtensions], because the importer has a generic URL-list
/// fallback. Folder scanning is intentionally limited to known export/note
/// formats and skips hidden tooling directories such as `.git` and `.obsidian`.
class ImportFileDiscovery {
  const ImportFileDiscovery._();

  static const Set<String> supportedExtensions = {
    '.html',
    '.htm',
    '.json',
    '.csv',
    '.txt',
    '.md',
    '.markdown',
  };

  static bool isSupportedFile(String path) =>
      supportedExtensions.contains(_extension(path));

  /// Expands directories into their importable descendant files.
  ///
  /// Missing paths and explicit files are retained as-is so the existing batch
  /// importer can record unreadable/missing files and unknown text formats.
  static List<String> expandPaths(
    Iterable<String> paths, {
    bool recursive = true,
  }) {
    final expanded = <String>[];
    for (final path in paths) {
      final trimmed = path.trim();
      if (trimmed.isEmpty) continue;

      final directory = Directory(trimmed);
      if (directory.existsSync()) {
        expanded.addAll(
          listSupportedFiles(trimmed, recursive: recursive),
        );
        continue;
      }

      expanded.add(trimmed);
    }
    return expanded;
  }

  /// Lists supported files under [root] in deterministic lexicographic order.
  ///
  /// A directory that becomes unreadable during traversal is skipped rather
  /// than aborting the entire batch; the caller still reports files that were
  /// discovered before the failure.
  static List<String> listSupportedFiles(
    String root, {
    bool recursive = true,
    bool skipHiddenDirectories = true,
  }) {
    final rootDirectory = Directory(root);
    if (!rootDirectory.existsSync()) return const [];

    final result = <String>[];

    void walk(Directory directory) {
      List<FileSystemEntity> entities;
      try {
        entities = directory.listSync(followLinks: false);
      } on FileSystemException {
        return;
      }

      for (final entity in entities) {
        if (entity is Directory) {
          if (skipHiddenDirectories && _isHiddenName(entity.path)) {
            continue;
          }
          if (recursive) walk(entity);
        } else if (entity is File && isSupportedFile(entity.path)) {
          result.add(entity.path);
        }
      }
    }

    walk(rootDirectory);
    result.sort();
    return result;
  }

  static String _extension(String path) {
    final separator = path.lastIndexOf(RegExp(r'[\\/]'));
    final dot = path.lastIndexOf('.');
    if (dot <= separator) return '';
    return path.substring(dot).toLowerCase();
  }

  static String _name(String path) {
    final parts = path.split(RegExp(r'[\\/]'));
    return parts.isEmpty ? path : parts.last;
  }

  static bool _isHiddenName(String path) => _name(path).startsWith('.');
}
