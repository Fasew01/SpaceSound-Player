import 'dart:async';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:spacesound/core/network/network_client.dart';
import 'package:spacesound/core/network/network_route.dart';
import 'package:spacesound/core/network/route_racer.dart';
import 'package:spacesound/core/providers/app_providers.dart';
import 'package:spacesound/core/providers/network_providers.dart';
import 'package:spacesound/core/providers/settings_providers.dart';

/// What the diagnostics screen checks.
enum DiagCheck { soundCloud, soundCloudAudio, youtube, lrcLib, proxy }

/// Result state of one check.
enum CheckStatus { idle, running, ok, warn, fail }

/// One row of the diagnostics table.
final class CheckSnapshot {
  /// Creates a snapshot.
  const CheckSnapshot(this.status, this.message, [this.elapsed]);

  /// Not checked yet.
  static const CheckSnapshot idle = CheckSnapshot(CheckStatus.idle, '');

  /// State of the check.
  final CheckStatus status;

  /// Short text for the user.
  final String message;

  /// How long the check took.
  final Duration? elapsed;
}

/// Server side of the diagnostics screen: runs the live checks.
final class DiagnosticsController
    extends Notifier<Map<DiagCheck, CheckSnapshot>> {
  @override
  Map<DiagCheck, CheckSnapshot> build() => {
    for (final check in DiagCheck.values) check: CheckSnapshot.idle,
  };

  /// Runs every check in parallel.
  Future<void> runAll() async {
    await Future.wait([for (final check in DiagCheck.values) run(check)]);
  }

  /// Runs one check.
  Future<void> run(DiagCheck check) async {
    _set(check, const CheckSnapshot(CheckStatus.running, '...'));
    final stopwatch = Stopwatch()..start();
    try {
      final result = await _probe(check);
      _set(
        check,
        CheckSnapshot(result.status, result.message, stopwatch.elapsed),
      );
    } catch (error) {
      _set(
        check,
        CheckSnapshot(CheckStatus.fail, _short(error), stopwatch.elapsed),
      );
    }
  }

  Future<_Probe> _probe(DiagCheck check) async {
    switch (check) {
      case DiagCheck.soundCloud:
        final source = await ref.read(soundCloudSourceProvider.future);
        final tracks = await source.searchTracks('Daft Punk', limit: 10);
        if (tracks.isEmpty) return const _Probe(CheckStatus.warn, '0 tracks');
        final full = tracks.where((track) => !track.isPreview).length;
        return _Probe(CheckStatus.ok, '${tracks.length} tracks, $full full');
      case DiagCheck.soundCloudAudio:
        final source = await ref.read(soundCloudSourceProvider.future);
        final tracks = await source.searchTracks('Kevin MacLeod', limit: 10);
        final full = tracks.where((hit) => !hit.isPreview).toList();
        if (full.isEmpty) return const _Probe(CheckStatus.warn, 'no track');
        final track = full.first;
        final uri = await source.resolveStream(track.ref);
        // Windows gets a merged MP4 file, so check the file itself.
        if (uri.scheme == 'file') {
          final file = File.fromUri(uri);
          final exists = await file.exists();
          final bytes = exists ? await file.length() : 0;
          return _Probe(
            bytes > 0 ? CheckStatus.ok : CheckStatus.fail,
            'merged MP4, ${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB',
          );
        }
        final dio = ref.read(dioProvider);
        final response = await dio.get<ResponseBody>(
          uri.toString(),
          options: Options(
            responseType: ResponseType.stream,
            validateStatus: (status) => status != null,
            headers: {'Range': 'bytes=0-1023'},
          ),
        );
        final kind = uri.path.contains('master.m3u8') ? 'HLS bridge' : 'direct';
        return _Probe(
          response.statusCode == 200 || response.statusCode == 206
              ? CheckStatus.ok
              : CheckStatus.fail,
          '$kind, HTTP ${response.statusCode}',
        );
      case DiagCheck.youtube:
        final config = await ref.read(mirrorRepositoryProvider).load();
        final routes = config.toRoutes();
        if (routes.isEmpty) {
          return const _Probe(CheckStatus.warn, 'mirrors.json is empty');
        }
        final racer = ref.read(routeRacerProvider);
        final dio = ref.read(dioProvider);
        final result = await racer.race(routes, (route) async {
          final base = route.baseUri.toString();
          final uri = route.kind == RouteKind.piped
              ? '$base/streams/5NV6Rdv1a3I'
              : '$base/api/v1/videos/5NV6Rdv1a3I?fields=title';
          final response = await dio.get<dynamic>(
            uri,
            options: Options(responseType: ResponseType.plain),
          );
          if (response.statusCode != 200) {
            throw StateError('HTTP ${response.statusCode}');
          }
        });
        return _Probe(
          CheckStatus.ok,
          '${result.route.baseUri.host}, ${result.elapsed.inMilliseconds} ms, '
          '${routes.length} mirrors',
        );
      case DiagCheck.lrcLib:
        final dio = ref.read(dioProvider);
        final response = await dio.get<dynamic>(
          'https://lrclib.net/api/get',
          queryParameters: {
            'artist_name': 'Daft Punk',
            'track_name': 'Get Lucky',
            'duration': '248',
          },
        );
        if (response.statusCode != 200) {
          return _Probe(CheckStatus.fail, 'HTTP ${response.statusCode}');
        }
        final data = response.data;
        final synced =
            data is Map<String, dynamic> && data['syncedLyrics'] != null;
        return _Probe(
          CheckStatus.ok,
          synced ? 'synced lyrics' : 'plain lyrics',
        );
      case DiagCheck.proxy:
        final config = ref.read(proxyProvider);
        if (!config.isEnabled) {
          return const _Probe(CheckStatus.warn, 'proxy is off');
        }
        final client = createNetworkClient(proxy: config);
        try {
          final response = await client.get<dynamic>(
            'https://soundcloud.com/',
            options: Options(responseType: ResponseType.plain),
          );
          return _Probe(
            response.statusCode == 200 ? CheckStatus.ok : CheckStatus.fail,
            '${config.label}, HTTP ${response.statusCode}',
          );
        } finally {
          client.close(force: true);
        }
    }
  }

  void _set(DiagCheck check, CheckSnapshot snapshot) {
    state = {...state, check: snapshot};
  }

  String _short(Object error) {
    if (error is RouteRaceException) {
      return 'no route answered (${error.errors.length})';
    }
    final text = error is DioException
        ? '${error.type.name}: ${error.message ?? error.error}'
        : '$error';
    return text.length > 160 ? '${text.substring(0, 160)}...' : text;
  }
}

final class _Probe {
  const _Probe(this.status, this.message);

  final CheckStatus status;
  final String message;
}

/// Diagnostics state.
final diagnosticsProvider =
    NotifierProvider<DiagnosticsController, Map<DiagCheck, CheckSnapshot>>(
      DiagnosticsController.new,
    );

/// App version shown at the top of the screen.
final appVersionProvider = FutureProvider<String>((ref) async {
  final info = await PackageInfo.fromPlatform();
  return '${info.version} (${info.buildNumber})';
});

/// Log folder, current file and total size.
final logInfoProvider = FutureProvider<({String path, int bytes})>((ref) async {
  final logger = ref.watch(loggerProvider);
  var total = 0;
  try {
    await for (final entity in logger.logDirectory.list()) {
      if (entity is File) total += await entity.length();
    }
  } catch (_) {
    // The folder may not exist yet.
  }
  return (path: logger.logFilePath, bytes: total);
});
