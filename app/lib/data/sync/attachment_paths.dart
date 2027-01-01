/// Pure helpers for attachment storage paths, kind classification and
/// human-readable size formatting. No I/O, fully unit-testable.
class AttachmentPaths {
  const AttachmentPaths._();

  /// Builds the bucket-relative Storage path matching the RLS policy
  /// `storage.foldername(name)[1] = auth.uid()::text`:
  /// `<userId>/<itemId>/<uuid>-<safeFileName>`.
  static String buildStoragePath({
    required String userId,
    required String itemId,
    required String attachmentId,
    required String fileName,
  }) {
    final safe = sanitizeFileName(fileName);
    return '$userId/$itemId/$attachmentId-$safe';
  }

  /// Local-only placeholder path used before the file is uploaded.
  static String localPath(String attachmentId) => 'local://$attachmentId';

  /// Persisted local file URI for an attachment copied during import or
  /// created offline. Unlike [localPath], this points at readable bytes.
  static String localFileUri(String filePath) => Uri.file(filePath).toString();

  /// True when [storagePath] points at an on-device file rather than the
  /// placeholder namespace or remote Storage.
  static bool isLocalFileUri(String storagePath) =>
      storagePath.startsWith('file://');

  /// Returns the filesystem path represented by a local file URI, or null for
  /// placeholder and remote paths.
  static String? localFilePath(String storagePath) {
    if (!isLocalFileUri(storagePath)) return null;
    return Uri.tryParse(storagePath)?.toFilePath();
  }

  /// Strips path separators, control characters and characters that are
  /// unsafe in object keys; collapses whitespace and keeps the extension.
  static String sanitizeFileName(String raw) {
    var name = raw.trim();
    if (name.isEmpty) name = 'file';
    // Drop any directory component and illegal characters.
    name = name.split(RegExp(r'[\\/]')).last;
    name = name.replaceAll(RegExp(r'[^\w.\-\u4e00-\u9fff]+'), '_');
    name = name.replaceAll(RegExp(r'_+'), '_').replaceAll(RegExp(r'^_+|_+$'), '');
    if (name.isEmpty) name = 'file';
    // Avoid a leading dot (hidden file) and overly long names.
    if (name.startsWith('.')) name = 'file$name';
    if (name.length > 120) {
      final dot = name.lastIndexOf('.');
      if (dot > 0 && dot < name.length - 1) {
        name = '${name.substring(0, dot).substring(0, 100)}${name.substring(dot)}';
      } else {
        name = name.substring(0, 120);
      }
    }
    return name;
  }

  /// Best-effort MIME type from a file extension; null for unknown types.
  static String? mimeFromExtension(String fileName) {
    final dot = fileName.lastIndexOf('.');
    if (dot < 0 || dot == fileName.length - 1) return null;
    final ext = fileName.substring(dot + 1).toLowerCase();
    const map = {
      'png': 'image/png',
      'jpg': 'image/jpeg',
      'jpeg': 'image/jpeg',
      'gif': 'image/gif',
      'webp': 'image/webp',
      'svg': 'image/svg+xml',
      'pdf': 'application/pdf',
      'txt': 'text/plain',
      'md': 'text/markdown',
      'csv': 'text/csv',
      'mp4': 'video/mp4',
      'mov': 'video/quicktime',
      'mp3': 'audio/mpeg',
      'wav': 'audio/wav',
    };
    return map[ext];
  }

  /// Classifies a mime type into the SQL `kind` column.
  static String kindFromMime(String? mimeType) {
    final m = (mimeType ?? '').toLowerCase();
    if (m.startsWith('image/')) return 'image';
    if (m.startsWith('video/') || m.startsWith('audio/')) return 'snapshot';
    return 'file';
  }

  /// Human-readable byte size, e.g. `1.2 MB`.
  static String formatSize(int? bytes) {
    if (bytes == null || bytes <= 0) return '';
    const units = ['B', 'KB', 'MB', 'GB'];
    double value = bytes.toDouble();
    var unit = 0;
    while (value >= 1024 && unit < units.length - 1) {
      value /= 1024;
      unit++;
    }
    final text = unit == 0 ? value.toStringAsFixed(0) : value.toStringAsFixed(1);
    return '$text ${units[unit]}';
  }
}
