import 'dart:async';
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:spacesound/core/providers/settings_providers.dart';
import 'package:spacesound/features/my_space/domain/track_fingerprint.dart';
import 'package:spacesound/features/sources/models/source_track.dart';

/// Long-lived taste weights for artists and style tags.
///
/// Dislikes and 25% skips push weights down, 75%+ completions and likes push
/// them up. The weights stay in SharedPreferences, so they survive a restart.
final class TasteStore {
  /// Creates a store, loading saved weights from [prefs] when given.
  TasteStore({this.prefs}) {
    _load();
  }

  static const String _artistKey = 'taste.artistWeights';
  static const String _tagKey = 'taste.tagWeights';

  /// The strongest negative artist weight.
  static const int minArtistWeight = -80;

  /// The strongest positive artist weight.
  static const int maxArtistWeight = 30;

  /// Preferences where weights are stored; `null` keeps them in memory only.
  final SharedPreferences? prefs;
  final Map<String, int> _artists = <String, int>{};
  final Map<String, int> _tags = <String, int>{};

  /// Saved artist weights, for tests and diagnostics.
  Map<String, int> get artistWeights => Map<String, int>.unmodifiable(_artists);

  /// Saved tag weights, for tests and diagnostics.
  Map<String, int> get tagWeights => Map<String, int>.unmodifiable(_tags);

  void _load() {
    final prefs = this.prefs;
    if (prefs == null) return;
    _readMap(prefs.getString(_artistKey), _artists);
    _readMap(prefs.getString(_tagKey), _tags);
  }

  static void _readMap(String? raw, Map<String, int> target) {
    if (raw == null || raw.isEmpty) return;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return;
      for (final entry in decoded.entries) {
        final value = entry.value;
        if (value is int) target['${entry.key}'] = value;
        if (value is num) target['${entry.key}'] = value.round();
      }
    } catch (_) {
      // Corrupted data is ignored; the store starts empty.
    }
  }

  void _persist() {
    final prefs = this.prefs;
    if (prefs == null) return;
    unawaited(
      prefs.setString(_artistKey, jsonEncode(_artists)).catchError((Object _) {
        return false;
      }),
    );
    unawaited(
      prefs.setString(_tagKey, jsonEncode(_tags)).catchError((Object _) {
        return false;
      }),
    );
  }

  /// Current weight of [artist].
  int artistWeight(String artist) {
    final key = normalizeForMatch(artist);
    if (key.isEmpty) return 0;
    final direct = _artists[key];
    if (direct != null) return direct;
    final primary = primaryArtistKey(artist);
    return _artists[primary] ?? 0;
  }

  /// Sum of tag weights that match [track], clamped for scoring.
  int tagBiasFor(SourceTrack track) {
    var sum = 0;
    for (final key in tagKeysFor(track)) {
      final value = _tags[key];
      if (value != null) sum += value;
    }
    return sum.clamp(-30, 14);
  }

  /// Adds [delta] to the weight of [artist], clamped to safe bounds.
  void addArtist(String artist, int delta) {
    final key = primaryArtistKey(artist);
    if (key.isEmpty) return;
    final next = ((_artists[key] ?? 0) + delta).clamp(
      minArtistWeight,
      maxArtistWeight,
    );
    _artists[key] = next;
    _persist();
  }

  /// Adds [delta] to every style tag of [track].
  void addTags(SourceTrack track, int delta) {
    final keys = tagKeysFor(track);
    if (keys.isEmpty) return;
    for (final key in keys) {
      final next = ((_tags[key] ?? 0) + delta).clamp(-40, 20);
      _tags[key] = next;
    }
    _persist();
  }

  /// Removes all saved weights, for tests.
  void clear() {
    _artists.clear();
    _tags.clear();
    _persist();
  }
}

/// Normalised style keys of a track: genre and tags, split into words.
Set<String> tagKeysFor(SourceTrack track) {
  final keys = <String>{};
  void addText(String? raw) {
    if (raw == null || raw.trim().isEmpty) return;
    final normalized = normalizeForMatch(raw);
    if (normalized.isEmpty) return;
    keys.add(normalized);
    for (final word in normalized.split(' ')) {
      if (word.length >= 3) keys.add(word);
    }
  }

  addText(track.genre);
  for (final tag in track.tags) {
    addText(tag);
  }
  return keys;
}

/// Taste weights shared by My Space, the player and backups.
final tasteStoreProvider = Provider<TasteStore>((ref) {
  try {
    final settings = ref.watch(settingsRepositoryProvider);
    return TasteStore(prefs: settings.prefs);
  } catch (_) {
    return TasteStore();
  }
});
