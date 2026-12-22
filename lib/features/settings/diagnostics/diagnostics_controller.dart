import 'dart:async';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:spacesound/core/audio/stream_request_headers.dart';
import 'package:spacesound/core/network/network_client.dart';
import 'package:spacesound/core/network/route_racer.dart';
import 'package:spacesound/core/providers/app_providers.dart';
import 'package:spacesound/core/providers/network_providers.dart';
import 'package:spacesound/core/providers/settings_providers.dart';
import 'package:spacesound/features/lyrics/lyrics_providers.dart';

/// What the diagnostics screen checks.
enum DiagCheck {
  soundCloud,
  soundCloudAudio,
  audius,
  rusMp3,
  youtubeMusic,
  youtubeMirrors,
  lrcLib,
  genius,
  proxy,
}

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
        // A bridge playlist answering HTTP 200 proves only that the local
        // server is alive. Follow the playlist to the first real media
        // segment and download 16-32 KB of audio through it.
        final audioUri = uri.path.toLowerCase().endsWith('.m3u8')
            ? await _resolveFirstSegment(dio, uri)
            : uri;
        final kind = uri.path.contains('master.m3u8')
            ? 'HLS bridge'
            : (audioUri != uri ? 'HLS' : 'direct');
        final response = await dio
            .get<ResponseBody>(
              audioUri.toString(),
              options: Options(
                responseType: ResponseType.stream,
                validateStatus: (status) => status != null,
                receiveTimeout: const Duration(seconds: 8),
                connectTimeout: const Duration(seconds: 8),
                headers: const {'Range': 'bytes=0-32767'},
              ),
            )
            .timeout(const Duration(seconds: 10));
        final body = response.data;
        var received = 0;
        if (body != null) {
          try {
            await for (final chunk in body.stream.timeout(
              const Duration(seconds: 8),
            )) {
              received += chunk.length;
              if (received >= _minProbeAudioBytes) break;
            }
          } catch (_) {
            // Report the bytes received before the stream failed.
          }
        }
        final statusOk =
            response.statusCode == 200 || response.statusCode == 206;
        final ok = statusOk && received >= _minProbeAudioBytes;
        return _Probe(
          ok ? CheckStatus.ok : CheckStatus.fail,
          '$kind, HTTP ${response.statusCode}, $received B audio',
        );
      case DiagCheck.audius:
        final client = await ref.read(audiusClientProvider.future);
        await client.refreshNodes();
        try {
          final tracks = await (await ref.read(audiusSourceProvider.future))
              .searchTracks('audius', limit: 5);
          // Also verify a stream resolves for a full track.
          final full = tracks.where((t) => !t.isPreview).toList();
          if (full.isNotEmpty) {
            await (await ref.read(audiusSourceProvider.future))
                .resolveStream(full.first.ref);
          }
          return _Probe(
            tracks.isEmpty ? CheckStatus.warn : CheckStatus.ok,
            '${client.cachedNodes.length} nodes, ${tracks.length} tracks',
          );
        } catch (error) {
          return _Probe(
            CheckStatus.fail,
            '${client.cachedNodes.length} nodes, search failed',
          );
        }
      case DiagCheck.rusMp3:
        final source = await ref.read(rusMp3SourceProvider.future);
        final tracks = await source.searchTracks('Daft Punk', limit: 5);
        if (tracks.isEmpty) return const _Probe(CheckStatus.warn, '0 tracks');
        // Search hits are not enough: resolve the real MP3 URL and read the
        // first bytes through the same headers the native player sends.
        final uri = await source.resolveStream(tracks.first.ref);
        final dio = ref.read(dioProvider);
        final response = await dio
            .get<ResponseBody>(
              uri.toString(),
              options: Options(
                responseType: ResponseType.stream,
                validateStatus: (status) => status != null,
                receiveTimeout: const Duration(seconds: 8),
                connectTimeout: const Duration(seconds: 8),
                headers: <String, String>{
                  ...StreamRequestHeaders.forUri(uri),
                  'Range': 'bytes=0-32767',
                },
              ),
            )
            .timeout(const Duration(seconds: 10));
        final body = response.data;
        var received = 0;
        if (body != null) {
          try {
            await for (final chunk in body.stream.timeout(
              const Duration(seconds: 8),
            )) {
              received += chunk.length;
              if (received >= _minProbeAudioBytes) break;
            }
          } catch (_) {
            // Report the bytes received before the stream failed.
          }
        }
        final statusOk =
            response.statusCode == 200 || response.statusCode == 206;
        final ok = statusOk && received >= _minProbeAudioBytes;
        final kind = (response.headers.value('content-type') ?? '?')
            .split(';')
            .first
            .trim();
        return _Probe(
          ok ? CheckStatus.ok : CheckStatus.fail,
          '${tracks.length} tracks, HTTP ${response.statusCode}, '
          '$kind, $received B audio',
        );
      case DiagCheck.youtubeMusic:
        final source = ref.read(youtubeMusicSourceProvider);
        final tracks = await source.searchTracks('Daft Punk', limit: 5);
        if (tracks.isEmpty) {
          return const _Probe(CheckStatus.warn, '0 tracks');
        }
        final official = tracks.where((t) => t.isOfficial).length;
        return _Probe(
          CheckStatus.ok,
          '${tracks.length} tracks, $official official',
        );
      case DiagCheck.youtubeMirrors:
        try {
          final source = await ref.read(youtubeSourceProvider.future);
          final tracks = await source.searchTracks('music', limit: 5);
          if (tracks.isEmpty) {
            return const _Probe(CheckStatus.warn, '0 tracks');
          }
          final full = tracks.where((t) => !t.isPreview).toList();
          if (full.isNotEmpty) {
            await source.resolveStream(full.first.ref);
          }
          return _Probe(
            CheckStatus.ok,
            '${tracks.length} tracks, ${full.length} full',
          );
        } catch (error) {
          return const _Probe(CheckStatus.fail, 'search failed');
        }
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
      case DiagCheck.genius:
        final provider = ref.read(geniusLyricsProvider);
        final lyrics = await provider.fetchLyrics(
          title: 'Get Lucky',
          artist: 'Daft Punk',
        );
        if (lyrics == null || lyrics.isEmpty) {
          return const _Probe(CheckStatus.warn, 'no lyrics');
        }
        final length = (lyrics.plain ?? '').length;
        return _Probe(CheckStatus.ok, 'plain lyrics, $length chars');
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

  /// A real audio segment is tens of kilobytes; less than this means the
  /// bridge or CDN returned an error page/empty body rather than media.
  static const int _minProbeAudioBytes = 16 * 1024;

  Future<Uri> _resolveFirstSegment(Dio dio, Uri playlist) async {
    var current = playlist;
    for (var depth = 0; depth < 3; depth++) {
      final response = await dio
          .get<String>(
            current.toString(),
            options: Options(
              responseType: ResponseType.plain,
              validateStatus: (status) => status != null,
              receiveTimeout: const Duration(seconds: 8),
              connectTimeout: const Duration(seconds: 8),
            ),
          )
          .timeout(const Duration(seconds: 10));
      if (response.statusCode != 200) {
        throw StateError('playlist HTTP ${response.statusCode}');
      }
      final text = response.data ?? '';
      String? first;
      for (final raw in text.split('\n')) {
        final line = raw.trim();
        if (line.isEmpty || line.startsWith('#')) continue;
        first = line;
        break;
      }
      if (first == null) throw StateError('playlist has no segments');
      final resolved = current.resolve(first);
      if (!resolved.path.toLowerCase().endsWith('.m3u8')) return resolved;
      current = resolved;
    }
    throw StateError('playlist nesting is too deep');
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
