import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

/// Persisted library list presentation state.
///
/// Filter values are stored as normalized non-empty strings. Unknown enum
/// values from an older/newer build are discarded by [LibraryViewState.fromJson]
/// so a corrupted preference row cannot prevent the library from opening.
class LibraryViewState {
  const LibraryViewState({
    this.sortOrder = 'newest',
    this.tag,
    this.collection,
    this.category,
    this.source,
    this.status,
  });

  static const Set<String> supportedSortOrders = {
    'newest',
    'oldest',
    'title',
    'source',
    'clipped',
  };

  static const Set<String> supportedStatusFilters = {
    'pending',
    'failed',
    'ready',
  };

  final String sortOrder;
  final String? tag;
  final String? collection;
  final String? category;
  final String? source;
  final String? status;

  bool get hasFilters =>
      tag != null ||
      collection != null ||
      category != null ||
      source != null ||
      status != null;

  Map<String, dynamic> toJson() => <String, dynamic>{
        'sortOrder': sortOrder,
        if (tag != null) 'tag': tag,
        if (collection != null) 'collection': collection,
        if (category != null) 'category': category,
        if (source != null) 'source': source,
        if (status != null) 'status': status,
      };

  factory LibraryViewState.fromJson(Map<String, dynamic> json) {
    String? normalized(String? value) {
      final trimmed = value?.trim();
      return (trimmed == null || trimmed.isEmpty) ? null : trimmed;
    }

    final sortOrder = normalized(json['sortOrder'] as String?) ?? 'newest';
    final status = normalized(json['status'] as String?);

    return LibraryViewState(
      sortOrder: supportedSortOrders.contains(sortOrder)
          ? sortOrder
          : 'newest',
      tag: normalized(json['tag'] as String?),
      collection: normalized(json['collection'] as String?),
      category: normalized(json['category'] as String?),
      source: normalized(json['source'] as String?),
      status: status != null && supportedStatusFilters.contains(status)
          ? status
          : null,
    );
  }
}

/// Stores the active library sort and filters across app restarts.
abstract class LibraryViewPreferences {
  Future<LibraryViewState?> load();

  Future<void> save(LibraryViewState state);

  Future<void> clear();
}

/// SharedPreferences-backed implementation. Persistence is best-effort: a
/// missing plugin, corrupted row or storage failure must not block the library.
class SharedPreferencesLibraryViewPreferences
    implements LibraryViewPreferences {
  SharedPreferencesLibraryViewPreferences({
    SharedPreferences? preferences,
  })
      // ignore: prefer_initializing_formals
      : _preferences = preferences;

  static const String _key = 'library_view_state:v1';

  SharedPreferences? _preferences;

  Future<SharedPreferences> _prefs() async {
    return _preferences ??= await SharedPreferences.getInstance();
  }

  @override
  Future<LibraryViewState?> load() async {
    try {
      final prefs = await _prefs();
      final raw = prefs.getString(_key);
      if (raw == null || raw.trim().isEmpty) return null;
      final decoded = jsonDecode(raw);
      if (decoded is! Map<String, dynamic>) return null;
      return LibraryViewState.fromJson(decoded);
    } catch (_) {
      return null;
    }
  }

  @override
  Future<void> save(LibraryViewState state) async {
    try {
      final prefs = await _prefs();
      await prefs.setString(_key, jsonEncode(state.toJson()));
    } catch (_) {
      // View preferences are a convenience and must not break filtering.
    }
  }

  @override
  Future<void> clear() async {
    try {
      final prefs = await _prefs();
      await prefs.remove(_key);
    } catch (_) {}
  }
}
