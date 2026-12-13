import 'ai_result.dart';

/// Abstraction over AI backends. Cloud and on-device local models implement
/// the same contract so the rest of the app can swap providers at runtime.
abstract class AiProvider {
  /// Stable provider id persisted in settings.
  String get id;

  /// Produces summary, suggested category path and tags for one item.
  Future<AiOrganizeResult> organize({
    required String title,
    required String content,
    String? siteName,
  });
}
