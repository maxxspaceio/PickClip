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

  /// Embedding endpoint for semantic search. Defaults to the same base URL as
  /// the chat API; point it at an embedding-capable service (豆包 Ark
  /// doubao-embedding, OpenAI text-embedding-3-small, etc.).
  /// Leave CLOUD_EMBEDDING_API_KEY empty to reuse CLOUD_AI_API_KEY.
  static const String cloudEmbeddingApiKey =
      String.fromEnvironment('CLOUD_EMBEDDING_API_KEY', defaultValue: '');
  static const String cloudEmbeddingBaseUrl = String.fromEnvironment(
    'CLOUD_EMBEDDING_BASE_URL',
    defaultValue: '',
  );

  /// Embedding model name. Defaults to bge-m3 (1024 dims), matching the
  /// `vector(1024)` column in 0001_init.sql. Switching to a 1536-dim model
  /// requires altering the embeddings column and match_items signature.
  static const String cloudEmbeddingModel =
      String.fromEnvironment('CLOUD_EMBEDDING_MODEL', defaultValue: 'bge-m3');
  static const int cloudEmbeddingDims =
      int.fromEnvironment('CLOUD_EMBEDDING_DIMS', defaultValue: 1024);

  /// OAuth deep-link redirect URI passed to `signInWithOAuth`. Must match the
  /// redirect URL registered in Supabase Dashboard → Authentication → URL
  /// Configuration, and the native deep-link scheme (Android intent-filter /
  /// iOS URL scheme). Override with `WEAVECLIP_OAUTH_REDIRECT` for a
  /// per-platform callback (e.g. `weaveclip://auth-callback`).
  static const String oauthRedirectUrl = String.fromEnvironment(
    'WEAVECLIP_OAUTH_REDIRECT',
    defaultValue: 'weaveclip://auth-callback',
  );

  static bool get hasSupabase =>
      supabaseUrl.isNotEmpty && supabaseAnonKey.isNotEmpty;
}
