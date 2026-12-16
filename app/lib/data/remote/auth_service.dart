import 'package:supabase_flutter/supabase_flutter.dart';
import 'oauth.dart';
import 'supabase_client.dart';

/// Thin wrapper around Supabase Auth. When Supabase is not configured the app
/// stays in local-only mode: [isAvailable] is false and callers fall back to a
/// local user id instead of throwing.
class AuthService {
  AuthService();

  SupabaseClient? get _client => SupabaseClientHolder.client;

  /// Whether a Supabase client has been initialized (env vars present).
  bool get isAvailable => _client != null;

  bool get isSignedIn => _client?.auth.currentUser != null;

  String? get userId => _client?.auth.currentUser?.id;

  String? get email => _client?.auth.currentUser?.email;

  Stream<AuthState> get authStateChanges =>
      _client?.auth.onAuthStateChange ?? const Stream.empty();

  Future<AuthResponse> signInWithPassword({
    required String email,
    required String password,
  }) {
    final client = _client;
    if (client == null) {
      throw StateError('Supabase 未配置，无法登录');
    }
    return client.auth.signInWithPassword(email: email, password: password);
  }

  Future<AuthResponse> signUp({
    required String email,
    required String password,
  }) {
    final client = _client;
    if (client == null) {
      throw StateError('Supabase 未配置，无法注册');
    }
    return client.auth.signUp(email: email, password: password);
  }

  /// Starts a third-party OAuth sign-in (Google / GitHub / ...). The browser
  /// opens; the SDK exchanges the callback deep link automatically and the
  /// session arrives via [authStateChanges]. Returns whether the browser was
  /// launched.
  Future<bool> signInWithOAuth(
    OAuthProvider provider, {
    String? redirectTo,
  }) async {
    final client = _client;
    if (client == null) {
      throw StateError('Supabase 未配置，无法使用第三方登录');
    }
    return client.auth.signInWithOAuth(
      provider,
      redirectTo: redirectTo ?? buildOAuthRedirectUri(),
    );
  }

  Future<void> signOut() => _client?.auth.signOut() ?? Future<void>.value();
}
