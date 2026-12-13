/// Runtime configuration. Secrets are loaded from environment variables or
/// a local `.env` file (never committed; see root `.gitignore`).
class Env {
  Env._();

  static const String supabaseUrl =
      String.fromEnvironment('SUPABASE_URL', defaultValue: '');
  static const String supabaseAnonKey =
      String.fromEnvironment('SUPABASE_ANON_KEY', defaultValue: '');

  /// Cloud LLM API key used by [CloudAiProvider] (optional in MVP).
  static const String cloudAiApiKey =
      String.fromEnvironment('CLOUD_AI_API_KEY', defaultValue: '');

  /// OpenAI-compatible endpoint. Defaults to DeepSeek; override for 豆包 Ark,
  /// OpenAI or any compatible provider.
  static const String cloudAiBaseUrl = String.fromEnvironment(
    'CLOUD_AI_BASE_URL',
    defaultValue: 'https://api.deepseek.com',
  );

  /// Model name sent to the endpoint (e.g. deepseek-chat, doubao-seed-1.6).
  static const String cloudAiModel =
      String.fromEnvironment('CLOUD_AI_MODEL', defaultValue: 'deepseek-chat');

  static bool get hasSupabase =>
      supabaseUrl.isNotEmpty && supabaseAnonKey.isNotEmpty;
}
