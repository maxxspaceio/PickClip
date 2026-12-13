import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:uuid/uuid.dart';

import '../core/utils/url_normalizer.dart';
import '../data/models/clip_item.dart';
import '../data/remote/auth_service.dart';
import '../data/remote/supabase_client.dart';
import '../data/remote/supabase_items_api.dart';
import '../data/repositories/item_repository.dart';
import '../services/ai/ai_service.dart';
import '../services/import_export/exporter.dart';
import '../services/import_export/importer.dart';

/// Application-level state: item library, search query, auth, AI and IO
/// services.
class ClipStore extends ChangeNotifier {
  ClipStore({
    ItemRepository? repository,
    AuthService? auth,
    AiService? aiService,
    Exporter? exporter,
    Importer? importer,
  })  : _auth = auth ?? AuthService(),
        _repository = repository ??
            ItemRepository(remote: ClipStore._defaultRemote()),
        ai = aiService ?? AiService(),
        exporter = exporter ?? Exporter(),
        importer = importer ?? Importer() {
    _authSub = _auth.authStateChanges.listen((_) {
      if (!_loading) load();
    });
  }

  final AuthService _auth;
  final ItemRepository _repository;
  final AiService ai;
  final Exporter exporter;
  final Importer importer;

  final _uuid = const Uuid();
  List<ClipItem> _items = [];
  String _query = '';
  bool _loading = false;

  RealtimeChannel? _changesChannel;
  StreamSubscription<AuthState>? _authSub;

  List<ClipItem> get items => List.unmodifiable(_items);
  List<ClipItem> get filtered => _repository.search(_items, _query);
  String get query => _query;
  bool get loading => _loading;

  bool get isSignedIn => _auth.isSignedIn;
  String? get signedInEmail => _auth.email;
  Object? get lastSyncError => _repository.lastError;

  static SupabaseItemsApi? _defaultRemote() {
    final client = SupabaseClientHolder.client;
    return client == null ? null : SupabaseItemsApi(client);
  }

  Future<void> load() async {
    _loading = true;
    notifyListeners();
    _items = await _repository.fetchAll();
    _loading = false;
    _subscribeRemote();
    notifyListeners();
  }

  void setQuery(String value) {
    _query = value;
    notifyListeners();
  }

  Future<ClipItem> capture({
    required String url,
    String? title,
    String? content,
    String? siteName,
  }) async {
    final now = DateTime.now().toUtc();
    final canonical = UrlNormalizer.canonicalize(url);
    final aiResult = await ai.organize(
      title: title ?? canonical,
      content: content ?? '',
      siteName: siteName,
    );

    final item = ClipItem(
      id: _uuid.v4(),
      userId: _auth.userId ?? 'local-user',
      canonicalUrl: canonical,
      url: url,
      title: (title == null || title.isEmpty) ? canonical : title,
      contentHash: content == null ? null : UrlNormalizer.contentHash(content),
      siteName: siteName,
      excerpt: aiResult.summary.isEmpty ? null : aiResult.summary,
      categoryPath: aiResult.categoryPath,
      tagIds: aiResult.tags,
      clippedAt: now,
      createdAt: now,
      updatedAt: now,
    );
    await _repository.add(item);
    await load();
    return item;
  }

  Future<ClipItem?> getById(String id) => _repository.getById(id);

  Future<void> delete(String id) async {
    await _repository.softDelete(id);
    await load();
  }

  // ---------------------------------------------------------------------------
  // Auth
  // ---------------------------------------------------------------------------

  Future<void> signIn(String email, String password) async {
    await _auth.signInWithPassword(email: email, password: password);
    await load();
  }

  Future<void> signUp(String email, String password) async {
    await _auth.signUp(email: email, password: password);
    await load();
  }

  Future<void> signOut() async {
    await _auth.signOut();
    await load();
  }

  /// Distinct tags with occurrence counts, for the tags view.
  Map<String, int> get tagCounts {
    final counts = <String, int>{};
    for (final item in _items) {
      for (final tag in item.tagIds) {
        counts[tag] = (counts[tag] ?? 0) + 1;
      }
    }
    return counts;
  }

  /// Distinct collection / category paths, for the collections view.
  List<String> get categoryPaths {
    return _items
        .map((e) => e.categoryPath)
        .whereType<String>()
        .where((p) => p.isNotEmpty)
        .toSet()
        .toList();
  }

  void _subscribeRemote() {
    final client = SupabaseClientHolder.client;
    if (client == null || _changesChannel != null) return;
    final channel = client.channel('items-changes');
    channel
        .onPostgresChanges(
          event: PostgresChangeEvent.all,
          schema: 'public',
          table: 'items',
          callback: (_) {
            if (!_loading) load();
          },
        )
        .subscribe();
    _changesChannel = channel;
  }

  @override
  void dispose() {
    _authSub?.cancel();
    _changesChannel?.unsubscribe();
    super.dispose();
  }
}
