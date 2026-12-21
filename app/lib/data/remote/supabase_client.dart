import 'package:supabase_flutter/supabase_flutter.dart';
import '../../core/env.dart';

/// Singleton wrapper around the Supabase client. When [Env.hasSupabase] is
/// false the app runs in local-only mode and remote calls degrade to empty
/// results instead of throwing.
class SupabaseClientHolder {
  SupabaseClientHolder._();

  static SupabaseClient? _client;

  static SupabaseClient? get client => _client;
  static bool get isAvailable => _client != null;

  static Future<void> init() async {
    if (!Env.hasSupabase) return;
    final result = await Supabase.initialize(
      url: Env.supabaseUrl,
      publishableKey: Env.supabaseAnonKey,
    );
    _client = result.client;
  }

  static String? get currentUserId => _client?.auth.currentUser?.id;
}
