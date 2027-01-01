import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../../data/sync/attachment_paths.dart';

/// Result of copying one imported Markdown attachment into app-managed
/// storage.
class ImportedAttachmentFile {
  const ImportedAttachmentFile({
    required this.path,
    required this.sizeBytes,
  });

  final String path;
  final int sizeBytes;
}

/// Copies local files referenced by imported notes into the app's documents
/// directory. The source vault is not modified, and copied files are grouped
/// by the destination item so deletion and future uploads have a stable
/// local location.
class ImportAttachmentStore {
  ImportAttachmentStore({
    Directory? rootDirectory,
    Future<Directory> Function()? resolveRoot,
  })  : // The public parameter names are intentionally different from the
        // private fields so callers do not need to pass library-private names.
        // ignore: prefer_initializing_formals
        _rootDirectory = rootDirectory,
        // ignore: prefer_initializing_formals
        _resolveRoot = resolveRoot;

  final Directory? _rootDirectory;
  final Future<Directory> Function()? _resolveRoot;

  Future<ImportedAttachmentFile> copy({
    required String sourcePath,
    required String itemId,
    required String attachmentId,
    required String fileName,
  }) async {
    final source = File(sourcePath);
    if (!await source.exists()) {
      throw FileSystemException('Attachment source does not exist', sourcePath);
    }

    final root = _rootDirectory ??
        await (_resolveRoot?.call() ?? getApplicationDocumentsDirectory());
    final directory = Directory(
      p.join(root.path, 'pickclip_attachments', itemId),
    );
    await directory.create(recursive: true);

    final safeName = AttachmentPaths.sanitizeFileName(fileName);
    final destination = File(
      p.join(directory.path, '$attachmentId-$safeName'),
    );

    // Re-imports and retries use a stable attachment id. Replace a stale copy
    // so the persisted bytes match the current source file.
    if (await destination.exists()) {
      await destination.delete();
    }
    await source.copy(destination.path);

    return ImportedAttachmentFile(
      path: destination.path,
      sizeBytes: await destination.length(),
    );
  }
}
