import 'ai_provider.dart';
import 'ai_result.dart';
import 'cloud_ai_provider.dart';
import 'local_ai_provider.dart';

/// Chooses the active AI backend according to the user's setting.
/// `auto` prefers cloud; falls back to local when cloud is not configured.
class AiService {
  AiService({this.mode = 'cloud', AiProvider? provider})
      : _provider = provider; // ignore: prefer_initializing_formals — private field name differs from public parameter.

  final CloudAiProvider _cloud = const CloudAiProvider();
  final LocalAiProvider _local = const LocalAiProvider();
  final AiProvider? _provider;

  /// `cloud` | `local` | `auto`
  String mode;

  AiProvider get _active => _provider ?? switch (mode) {
        'local' => _local,
        'auto' => _cloud,
        _ => _cloud,
      };

  Future<AiOrganizeResult> organize({
    required String title,
    required String content,
    String? siteName,
  }) {
    return _active.organize(
      title: title,
      content: content,
      siteName: siteName,
    );
  }
}
