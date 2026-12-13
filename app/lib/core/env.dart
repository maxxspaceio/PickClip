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
  static const String cloudAiBaseUrl =
      String.fromEnvironment('CLOUD_AI_BASE_URL', defaultValue: '');

  static bool get hasSupabase =>
      supabaseUrl.isNotEmpty && supabaseAnonKey.isNotEmpty;
}
