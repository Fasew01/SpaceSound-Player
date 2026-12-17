import 'dart:convert';
import 'dart:io';

import 'package:spacesound/core/db/app_database.dart';
import 'package:spacesound/core/storage/settings_repository.dart';

/// Exports and imports the local profile (likes, dislikes, history, queue
/// and the player volume/mute settings).
abstract final class ProfileBackup {
  /// Builds a JSON-friendly map of the whole profile.
  static Future<Map<String, dynamic>> exportData(
    AppDatabase db, {
    SettingsRepository? settings,
  }) async {
    final likes = await db.select(db.likes).get();
    final dislikes = await db.select(db.dislikes).get();
    final history = await db.select(db.historyEntries).get();
    final queue = await db.select(db.queueItems).get();
    final loaded = settings?.load();
    return <String, dynamic>{
      'version': 2,
      'likes': likes.map((e) => e.toJson()).toList(),
      'dislikes': dislikes.map((e) => e.toJson()).toList(),
      'history': history.map((e) => e.toJson()).toList(),
      'queue': queue.map((e) => e.toJson()).toList(),
      if (loaded != null)
        'playback': <String, dynamic>{
          'volume': SettingsRepository.sanitizeVolume(loaded.volume),
          'muted': loaded.muted,
        },
    };
  }

  /// Replaces the local profile with [data].
  static Future<void> importData(
    AppDatabase db,
    Map<String, dynamic> data, {
    SettingsRepository? settings,
  }) async {
    await db.delete(db.likes).go();
    await db.delete(db.dislikes).go();
    await db.delete(db.historyEntries).go();
    await db.delete(db.queueItems).go();
    for (final raw in (data['likes'] as List? ?? const [])) {
      await db
          .into(db.likes)
          .insert(Like.fromJson(raw as Map<String, dynamic>));
    }
    for (final raw in (data['dislikes'] as List? ?? const [])) {
      await db
          .into(db.dislikes)
          .insert(Dislike.fromJson(raw as Map<String, dynamic>));
    }
    for (final raw in (data['history'] as List? ?? const [])) {
      await db
          .into(db.historyEntries)
          .insert(HistoryEntry.fromJson(raw as Map<String, dynamic>));
    }
    for (final raw in (data['queue'] as List? ?? const [])) {
      await db
          .into(db.queueItems)
          .insert(QueueItem.fromJson(raw as Map<String, dynamic>));
    }
    final playback = data['playback'];
    if (settings != null && playback is Map) {
      final volume = playback['volume'];
      final muted = playback['muted'];
      await settings.savePlaybackVolume(
        volume: SettingsRepository.sanitizeVolume(
          volume is num ? volume : null,
        ),
        muted: muted is bool ? muted : false,
      );
    }
  }

  /// Writes the profile to [file].
  static Future<void> toFile(
    AppDatabase db,
    File file, {
    SettingsRepository? settings,
  }) async {
    final data = await exportData(db, settings: settings);
    await file.writeAsString(const JsonEncoder.withIndent('  ').convert(data));
  }

  /// Reads the profile from [file].
  static Future<void> fromFile(
    AppDatabase db,
    File file, {
    SettingsRepository? settings,
  }) async {
    final text = await file.readAsString();
    await importData(
      db,
      jsonDecode(text) as Map<String, dynamic>,
      settings: settings,
    );
  }
}
