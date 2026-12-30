import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

/// Persisted reader position for one clipped item.
class ReaderProgress {
  const ReaderProgress({
    required this.fraction,
    this.contentHash,
  });

  /// Normalized 0–1 scroll position. Pixel offsets are intentionally not
  /// stored because viewport and font metrics can change between launches.
  final double fraction;

  /// Optional content hash used to discard a position when the body changed.
  final String? contentHash;
}

/// Stores reader scroll progress across app restarts.
abstract class ReaderProgressStore {
  Future<ReaderProgress?> load(
    String itemId, {
    String? contentHash,
  });

  Future<void> save(
    String itemId,
    double fraction, {
    String? contentHash,
  });

  Future<void> clear(String itemId);
}

/// SharedPreferences-backed implementation. All read/write failures are
/// best-effort: reader progress is a convenience and must not block reading.
class SharedPreferencesReaderProgressStore implements ReaderProgressStore {
  SharedPreferencesReaderProgressStore({
    SharedPreferences? preferences,
  })
      // ignore: prefer_initializing_formals
      : _preferences = preferences;

  SharedPreferences? _preferences;

  Future<SharedPreferences> _prefs() async {
    return _preferences ??= await SharedPreferences.getInstance();
  }

  String _key(String itemId) => 'reader_progress:$itemId';

  @override
  Future<ReaderProgress?> load(
    String itemId, {
    String? contentHash,
  }) async {
    try {
      final prefs = await _prefs();
      final raw = prefs.getString(_key(itemId));
      if (raw == null || raw.trim().isEmpty) return null;

      final decoded = jsonDecode(raw);
      if (decoded is! Map<String, dynamic>) return null;

      final fraction = (decoded['fraction'] as num?)?.toDouble();
      if (fraction == null ||
          !fraction.isFinite ||
          fraction < 0 ||
          fraction > 1) {
        return null;
      }

      final savedHash = decoded['hash'] as String?;
      // Existing rows without a hash remain usable. When both current and
      // saved hashes exist but differ, the old normalized position may not
      // correspond to the current body.
      if (contentHash != null &&
          contentHash.isNotEmpty &&
          savedHash != null &&
          savedHash.isNotEmpty &&
          savedHash != contentHash) {
        return null;
      }

      return ReaderProgress(
        fraction: fraction.clamp(0.0, 1.0).toDouble(),
        contentHash: savedHash,
      );
    } catch (_) {
      return null;
    }
  }

  @override
  Future<void> save(
    String itemId,
    double fraction, {
    String? contentHash,
  }) async {
    if (!fraction.isFinite || fraction < 0 || fraction > 1) return;

    try {
      final prefs = await _prefs();
      if (fraction == 0) {
        await prefs.remove(_key(itemId));
        return;
      }

      final payload = <String, dynamic>{
        'fraction': fraction,
        if (contentHash != null && contentHash.isNotEmpty)
          'hash': contentHash,
        'updatedAt': DateTime.now().toUtc().toIso8601String(),
      };
      await prefs.setString(_key(itemId), jsonEncode(payload));
    } catch (_) {
      // Persistence is best-effort; the in-session reader remains usable.
    }
  }

  @override
  Future<void> clear(String itemId) async {
    try {
      final prefs = await _prefs();
      await prefs.remove(_key(itemId));
    } catch (_) {}
  }
}
