import 'dart:convert';
import 'dart:io';

import 'package:spacesound/core/config/network_limits.dart';

/// Keeps the SoundCloud `client_id` in a small file, so a restart does not
/// need a fresh web scrape.
final class ClientIdStore {
  /// Creates the store. [directory] returns the folder for the cache file.
  ClientIdStore({
    required this.directory,
    this.ttl = NetworkLimits.clientIdTtl,
    DateTime Function()? clock,
  }) : _clock = clock ?? DateTime.now;

  /// Folder that keeps the cache file.
  final Future<Directory> Function() directory;

  /// How long a cached id is used.
  final Duration ttl;

  final DateTime Function() _clock;

  /// Cached id, or `null` when missing or older than [ttl].
  Future<String?> read() async {
    try {
      final file = await _file();
      if (!file.existsSync()) return null;
      final json = jsonDecode(await file.readAsString());
      if (json is! Map<String, dynamic>) return null;
      final id = json['client_id'];
      final fetchedAt = DateTime.tryParse('${json['fetched_at'] ?? ''}');
      if (id is! String || id.isEmpty || fetchedAt == null) return null;
      if (_clock().difference(fetchedAt) > ttl) return null;
      return id;
    } catch (_) {
      return null;
    }
  }

  /// Saves [clientId] with the current time.
  Future<void> write(String clientId) async {
    try {
      final file = await _file();
      await file.writeAsString(
        jsonEncode({
          'client_id': clientId,
          'fetched_at': _clock().toIso8601String(),
        }),
      );
    } catch (_) {
      // The cache is an optimisation; a write failure must not break search.
    }
  }

  /// Drops the cached id, for example after a 401.
  Future<void> clear() async {
    try {
      final file = await _file();
      if (file.existsSync()) await file.delete();
    } catch (_) {
      // Ignored on purpose.
    }
  }

  Future<File> _file() async {
    final dir = await directory();
    await dir.create(recursive: true);
    return File(
      '${dir.path}${Platform.pathSeparator}soundcloud_client_id.json',
    );
  }
}
