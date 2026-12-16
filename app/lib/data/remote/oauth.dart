import 'package:supabase_flutter/supabase_flutter.dart';

import '../../core/env.dart';

/// A third-party sign-in option shown on the settings screen.
class OAuthOption {
  const OAuthOption({required this.provider, required this.label});

  final OAuthProvider provider;
  final String label;
}

/// Providers offered in the MVP. Google and GitHub are the most common
/// desktop/mobile choices; more can be added here without touching the UI.
const List<OAuthOption> kOAuthOptions = [
  OAuthOption(provider: OAuthProvider.google, label: 'Google'),
  OAuthOption(provider: OAuthProvider.github, label: 'GitHub'),
];

/// Builds the redirect URI passed to `signInWithOAuth`.
///
/// [override] wins when provided (e.g. a per-platform deep link); otherwise the
/// [Env.oauthRedirectUrl] dart-define value is used. Trailing slashes are
/// stripped so the URI matches the Supabase dashboard registration exactly.
String buildOAuthRedirectUri({String? override}) {
  final raw = (override ?? Env.oauthRedirectUrl).trim();
  if (raw.isEmpty) return 'weaveclip://auth-callback';
  return raw.replaceAll(RegExp(r'/+$'), '');
}
