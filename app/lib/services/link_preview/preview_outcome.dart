/// Local, offline classification of a link-preview attempt.
///
/// The capture flow can surface why a preview did not produce an article:
/// an unusable URL, a fetch that returned no page, an empty decoded body, or
/// a login-walled / JS-rendered page that only exposed metadata. These reasons
/// are derived from pure local signals; this module never asserts a real
/// network status, Supabase row, login session or browser runtime.
library;

import 'link_metadata.dart';

/// Stage at which a preview stopped before yielding an article body.
enum PreviewFailureReason {
  /// The entered value is empty, uses a non-http scheme, or has no usable host.
  invalidUrl,

  /// No fetcher was configured, or the fetch returned no page (unreachable
  /// host, network error, timeout, or a non-HTML payload).
  unreachable,

  /// The fetched page decoded to an empty markup body.
  emptyBody,

  /// Metadata parsed successfully but no article body text could be
  /// extracted (login-walled or client-rendered page). The returned metadata
  /// is still usable for a URL-only clip.
  metadataOnly,
}

/// Result of one preview attempt: parsed [metadata] when available, and a
/// [reason] describing the failure or partial stage. [metadata] may be present
/// together with [PreviewFailureReason.metadataOnly] so the caller keeps the
/// recovered title / site name even when there is no body.
class PreviewOutcome {
  const PreviewOutcome({this.metadata, this.reason});

  /// Parsed page metadata; null when the attempt stopped before parsing.
  final LinkMetadata? metadata;

  /// Failure or partial-stage reason; null on a full success with body text.
  final PreviewFailureReason? reason;

  /// True when metadata was recovered (including a metadata-only page).
  bool get hasMetadata => metadata != null;

  /// True when the preview produced an article body ready for reading.
  bool get hasBody => metadata?.hasContent ?? false;

  /// True when the attempt stopped before any metadata could be recovered.
  bool get failed => metadata == null && reason != null;
}
