import '../../data/models/attachment.dart';

/// Outcome of retrying one local attachment's binary upload.
enum AttachmentUploadStatus {
  /// The attachment bytes were uploaded and the local row now points to
  /// Storage. Metadata synchronization is handled by the attachment sync.
  uploaded,

  /// The row already pointed to a remote Storage path.
  alreadyUploaded,

  /// The row has no local file URI (metadata-only placeholder).
  noLocalBytes,

  /// The app-managed local file is missing.
  missingLocalFile,

  /// The local file could not be read.
  unreadableLocalFile,

  /// No signed-in remote backend is available or it does not support uploads.
  remoteUnavailable,

  /// The upload attempt failed. The local file and row are retained for retry.
  failed,
}

class AttachmentUploadResult {
  const AttachmentUploadResult(
    this.status, {
    this.attachment,
    this.error,
  });

  factory AttachmentUploadResult.uploaded(Attachment attachment) =>
      AttachmentUploadResult(AttachmentUploadStatus.uploaded,
          attachment: attachment);

  factory AttachmentUploadResult.alreadyUploaded(Attachment attachment) =>
      AttachmentUploadResult(AttachmentUploadStatus.alreadyUploaded,
          attachment: attachment);

  factory AttachmentUploadResult.noLocalBytes() =>
      const AttachmentUploadResult(AttachmentUploadStatus.noLocalBytes);

  factory AttachmentUploadResult.missingLocalFile() =>
      const AttachmentUploadResult(AttachmentUploadStatus.missingLocalFile);

  factory AttachmentUploadResult.unreadableLocalFile(Object error) =>
      AttachmentUploadResult(
        AttachmentUploadStatus.unreadableLocalFile,
        error: error,
      );

  factory AttachmentUploadResult.remoteUnavailable() =>
      const AttachmentUploadResult(AttachmentUploadStatus.remoteUnavailable);

  factory AttachmentUploadResult.failed(Object error) =>
      AttachmentUploadResult(AttachmentUploadStatus.failed, error: error);

  final AttachmentUploadStatus status;
  final Attachment? attachment;
  final Object? error;

  bool get succeeded =>
      status == AttachmentUploadStatus.uploaded ||
      status == AttachmentUploadStatus.alreadyUploaded;
}
