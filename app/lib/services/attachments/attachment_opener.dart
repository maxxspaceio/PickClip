import 'dart:io';

import 'package:url_launcher/url_launcher.dart';

import '../../data/models/attachment.dart';

/// User-facing result of attempting to open an attachment.
enum AttachmentOpenStatus {
  opened,
  missingLocalFile,
  remoteUrlUnavailable,
  unsupported,
  launchFailed,
}

class AttachmentOpenResult {
  const AttachmentOpenResult(this.status, {this.uri});

  final AttachmentOpenStatus status;
  final Uri? uri;

  bool get isOpened => status == AttachmentOpenStatus.opened;
}

/// Opens attachment bytes with the platform's default application.
///
/// Imported Markdown attachments and offline-created files use a `file://`
/// URI. Uploaded attachments require a short-lived Storage URL resolved by
/// the repository. Metadata-only placeholders cannot be opened until their
/// bytes exist locally or in Storage.
class AttachmentOpener {
  AttachmentOpener({
    Future<bool> Function(Uri uri)? launch,
    Future<Uri?> Function(Attachment attachment)? resolveRemoteUrl,
    Future<bool> Function(String path)? fileExists,
  }) : _launch = launch ?? _defaultLaunch,
       // ignore: prefer_initializing_formals
       _resolveRemoteUrl = resolveRemoteUrl,
       _fileExists = fileExists ?? _defaultFileExists;

  final Future<bool> Function(Uri uri) _launch;
  final Future<Uri?> Function(Attachment attachment)? _resolveRemoteUrl;
  final Future<bool> Function(String path) _fileExists;

  static Future<bool> _defaultLaunch(Uri uri) =>
      launchUrl(uri, mode: LaunchMode.externalApplication);

  static Future<bool> _defaultFileExists(String path) => File(path).exists();

  Future<AttachmentOpenResult> open(Attachment attachment) async {
    final localPath = attachment.localFilePath;
    if (localPath != null) {
      if (!await _fileExists(localPath)) {
        return const AttachmentOpenResult(
          AttachmentOpenStatus.missingLocalFile,
        );
      }
      final uri = Uri.file(localPath);
      final launched = await _launch(uri);
      return AttachmentOpenResult(
        launched
            ? AttachmentOpenStatus.opened
            : AttachmentOpenStatus.launchFailed,
        uri: uri,
      );
    }

    if (attachment.isUploaded) {
      final uri = await _resolveRemoteUrl?.call(attachment);
      if (uri == null) {
        return const AttachmentOpenResult(
          AttachmentOpenStatus.remoteUrlUnavailable,
        );
      }
      final launched = await _launch(uri);
      return AttachmentOpenResult(
        launched
            ? AttachmentOpenStatus.opened
            : AttachmentOpenStatus.launchFailed,
        uri: uri,
      );
    }

    return const AttachmentOpenResult(AttachmentOpenStatus.unsupported);
  }
}
