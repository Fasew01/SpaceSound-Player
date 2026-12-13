import 'dart:convert';
import 'dart:io';

import 'package:spacesound/core/db/app_database.dart';

/// Exports and imports the local profile (likes, history, queue).
abstract final class ProfileBackup {
  /// Builds a JSON-friendly map of the whole profile.
  static Future<Map<String, dynamic>> exportData(AppDatabase db) async {
    final likes = await db.select(db.likes).get();
    final history = await db.select(db.historyEntries).get();
    final queue = await db.select(db.queueItems).get();
    return <String, dynamic>{
      'version': 1,
      'likes': likes.map((e) => e.toJson()).toList(),
      'history': history.map((e) => e.toJson()).toList(),
      'queue': queue.map((e) => e.toJson()).toList(),
    };
  }

  /// Replaces the local profile with [data].
  static Future<void> importData(
    AppDatabase db,
    Map<String, dynamic> data,
  ) async {
    await db.delete(db.likes).go();
    await db.delete(db.historyEntries).go();
    await db.delete(db.queueItems).go();
    for (final raw in (data['likes'] as List? ?? const [])) {
      await db
          .into(db.likes)
          .insert(Like.fromJson(raw as Map<String, dynamic>));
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
  }

  /// Writes the profile to [file].
  static Future<void> toFile(AppDatabase db, File file) async {
    final data = await exportData(db);
    await file.writeAsString(const JsonEncoder.withIndent('  ').convert(data));
  }

  /// Reads the profile from [file].
  static Future<void> fromFile(AppDatabase db, File file) async {
    final text = await file.readAsString();
    await importData(db, jsonDecode(text) as Map<String, dynamic>);
  }
}
