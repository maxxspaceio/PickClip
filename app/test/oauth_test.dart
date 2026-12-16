import 'package:flutter_test/flutter_test.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:weaveclip/data/local/local_store.dart';
import 'package:weaveclip/data/models/clip_item.dart';
import 'package:weaveclip/data/models/item_revision.dart';
import 'package:weaveclip/data/remote/auth_service.dart';
import 'package:weaveclip/data/remote/oauth.dart';
import 'package:weaveclip/data/repositories/item_repository.dart';
import 'package:weaveclip/state/clip_store.dart';

class _FakeLocalStore extends LocalStore {
  @override
  Future<List<ClipItem>> loadItems() async => <ClipItem>[];

  @override
  Future<void> saveItems(List<ClipItem> items) async {}

  @override
  Future<void> upsert(ClipItem item) async {}

  @override
  Future<void> delete(String id) async {}

  @override
  Future<void> saveRevision(ItemRevision revision) async {}

  @override
  Future<List<ItemRevision>> loadRevisions(String itemId) async => const [];

  @override
  Future<void> deleteRevisions(String itemId) async {}
}

class _FakeAuth extends AuthService {
  OAuthProvider? lastProvider;
  String? lastRedirect;
  bool launched = false;

  @override
  Stream<AuthState> get authStateChanges => const Stream.empty();

  @override
  bool get isSignedIn => false;

  @override
  Future<bool> signInWithOAuth(
    OAuthProvider provider, {
    String? redirectTo,
  }) async {
    lastProvider = provider;
    lastRedirect = redirectTo;
    launched = true;
    return true;
  }
}

void main() {
  group('buildOAuthRedirectUri', () {
    test('falls back to the default deep link when no override', () {
      expect(buildOAuthRedirectUri(), 'weaveclip://auth-callback');
    });

    test('uses the override and strips trailing slashes', () {
      expect(
        buildOAuthRedirectUri(override: 'https://example.com/callback/'),
        'https://example.com/callback',
      );
    });

    test('empty or whitespace override falls back to default', () {
      expect(buildOAuthRedirectUri(override: '   '), 'weaveclip://auth-callback');
      expect(buildOAuthRedirectUri(override: ''), 'weaveclip://auth-callback');
    });
  });

  group('kOAuthOptions', () {
    test('offers Google and GitHub', () {
      final names = kOAuthOptions.map((o) => o.provider.name).toList();
      expect(names, contains('google'));
      expect(names, contains('github'));
    });
  });

  group('AuthService.signInWithOAuth', () {
    test('throws StateError when Supabase is not configured', () async {
      final auth = AuthService();
      expect(
        () => auth.signInWithOAuth(OAuthProvider.google),
        throwsA(isA<StateError>()),
      );
    });
  });

  group('ClipStore.signInWithOAuth', () {
    test('delegates to auth with the built redirect and reloads', () async {
      final fakeAuth = _FakeAuth();
      final repo = ItemRepository(local: _FakeLocalStore());
      final store = ClipStore(auth: fakeAuth, repository: repo);

      await store.signInWithOAuth(OAuthProvider.github);

      expect(fakeAuth.launched, true);
      expect(fakeAuth.lastProvider, OAuthProvider.github);
      expect(fakeAuth.lastRedirect, 'weaveclip://auth-callback');
      // load() ran without throwing on an empty local cache.
      expect(store.items, isEmpty);
    });
  });
}
