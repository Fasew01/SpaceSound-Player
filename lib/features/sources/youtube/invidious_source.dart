import 'dart:async';

import 'package:dio/dio.dart';
import 'package:spacesound/core/audio/audio_engine.dart';
import 'package:spacesound/core/config/network_limits.dart';
import 'package:spacesound/features/sources/models/artwork_url.dart';
import 'package:spacesound/features/sources/models/source_track.dart';
import 'package:spacesound/features/sources/music_source.dart';
import 'package:spacesound/features/sources/stream_probe.dart';

/// Music source backed by the public Invidious API.
///
/// Searches with `/api/v1/search?q=...` and resolves a playable audio-only
/// stream through `/api/v1/videos/{videoId}`, picking the best
/// `m4a`/`opus`/`webm` adaptive format. Several mirror instances are tried.
final class InvidiousSource implements MusicSource {
  /// Creates the source. [instances] are tried in order; [baseUri] is a
  /// convenience for a single instance.
  InvidiousSource({
    required this.dio,
    Uri? baseUri,
    List<Uri>? instances,
    this.log,
  }) : instances =
           instances ?? (baseUri != null ? <Uri>[baseUri] : const <Uri>[]);

  /// HTTP client.
  final Dio dio;

  /// Mirror instances to try.
  final List<Uri> instances;

  /// Fastest working instance from the last resolve, tried first next time.
  Uri? _preferred;

  /// Optional log sink for mirror failures.
  final void Function(String message)? log;

  @override
  Future<List<SourceTrack>> searchTracks(
    String query, {
    int limit = 25,
    int offset = 0,
    CancelToken? cancelToken,
  }) async {
    Object? lastError;
    for (final base in instances) {
      try {
        final tracks = await _searchOne(base, query, limit, cancelToken);
        if (tracks.isNotEmpty) return tracks;
      } catch (error) {
        lastError = error;
        log?.call('invidious search ${base.host} failed: $error');
      }
    }
    if (lastError != null) throw lastError;
    return const <SourceTrack>[];
  }

  Future<List<SourceTrack>> _searchOne(
    Uri base,
    String query,
    int limit,
    CancelToken? cancelToken,
  ) async {
    final response = await dio.get<dynamic>(
      '${_base(base)}/api/v1/search',
      queryParameters: {'q': query},
      cancelToken: cancelToken,
    );
    final data = response.data;
    final items = data is List
        ? data
        : (data is Map<String, dynamic>
              ? (data['results'] as List? ??
                    data['items'] as List? ??
                    const <dynamic>[])
              : const <dynamic>[]);
    final out = <SourceTrack>[];
    for (final raw in items) {
      if (raw is! Map) continue;
      final map = raw.cast<String, dynamic>();
      final type = map['type']?.toString();
      if (type != null && type != 'video') continue;
      final videoId = map['videoId']?.toString() ?? map['id']?.toString();
      if (videoId == null || videoId.isEmpty) continue;
      final title = map['title']?.toString() ?? '';
      final author =
          (map['author'] ?? map['uploader'] ?? map['uploaderName'])
              ?.toString() ??
          '';
      final lengthRaw = map['lengthSeconds'] ?? map['duration'];
      final seconds = lengthRaw is num
          ? lengthRaw.toInt()
          : int.tryParse('$lengthRaw') ?? 0;
      final thumbs = map['videoThumbnails'];
      String? thumb;
      if (thumbs is List && thumbs.isNotEmpty) {
        Map? best;
        var bestWidth = -1;
        for (final entry in thumbs) {
          if (entry is! Map) continue;
          final width = (entry['width'] as num?)?.toInt() ?? 0;
          final quality = '${entry['quality'] ?? ''}'.toLowerCase();
          final qualityRank = quality.contains('maxres')
              ? 4
              : quality.contains('sd')
              ? 3
              : quality.contains('hq') || quality == 'high'
              ? 2
              : 1;
          final rank = qualityRank * 10000 + width;
          if (rank > bestWidth) {
            bestWidth = rank;
            best = entry;
          }
        }
        if (best != null) thumb = best['url']?.toString();
      }
      thumb ??= map['thumbnail']?.toString();
      out.add(
        SourceTrack(
          source: 'youtube',
          id: videoId,
          title: title,
          artist: author,
          duration: Duration(seconds: seconds),
          artworkUrl: upgradeYouTubeThumbnail(thumb, videoId: videoId),
          isPreview: false,
        ),
      );
      if (out.length >= limit) break;
    }
    return out;
  }

  @override
  Future<Uri> resolveStream(TrackRef ref) async {
    if (instances.isEmpty) {
      throw StateError('Invidious: no instances configured');
    }
    final ordered = <Uri>[
      if (_preferred != null && instances.contains(_preferred)) _preferred!,
      ...instances.where((uri) => uri != _preferred),
    ];
    final completer = Completer<Uri>();
    Object? lastError;
    var pending = ordered.length;
    Timer? graceTimer;
    var sawDefinitiveFailure = false;

    void failNow() {
      graceTimer?.cancel();
      if (completer.isCompleted) return;
      completer.completeError(
        lastError ??
            StateError('Invidious: no instance could resolve ${ref.sourceId}'),
      );
    }

    Future<void> attempt(Uri base) async {
      try {
        final uri = await _resolveOne(
          base,
          ref.sourceId,
        ).timeout(NetworkLimits.routeTimeout);
        if (uri == null) {
          throw StateError('Invidious returned no audio for ${ref.sourceId}');
        }
        if (!await StreamProbe.isPlayable(
          dio,
          uri,
          timeout: NetworkLimits.routeTimeout,
          requireAudio: true,
        )) {
          throw StateError('Invidious stream is not playable');
        }
        _preferred = base;
        graceTimer?.cancel();
        if (!completer.isCompleted) completer.complete(uri);
      } catch (error) {
        lastError ??= error;
        log?.call('invidious resolve ${base.host} failed: $error');
        pending--;
        if (completer.isCompleted) return;
        if (pending == 0) {
          failNow();
          return;
        }
        // A fast mirror that answered "no audio" is a clear signal. Give the
        // still-running instances a short grace window to answer, then fail
        // instead of waiting the full route timeout for a dead mirror.
        if (error is! TimeoutException && !sawDefinitiveFailure) {
          sawDefinitiveFailure = true;
          graceTimer = Timer(const Duration(milliseconds: 350), failNow);
        }
      }
    }

    for (final base in ordered) {
      unawaited(attempt(base));
    }
    return completer.future;
  }

  Future<Uri?> _resolveOne(Uri base, String videoId) async {
    final response = await dio.get<dynamic>(
      '${_base(base)}/api/v1/videos/$videoId',
    );
    final data = response.data;
    if (data is! Map<String, dynamic>) return null;
    final adaptive = data['adaptiveFormats'];
    final candidates = <Map<String, dynamic>>[];
    if (adaptive is List) {
      for (final entry in adaptive) {
        if (entry is Map) {
          final map = entry.cast<String, dynamic>();
          final type = (map['type'] ?? '').toString().toLowerCase();
          if (type.startsWith('audio/') || type.contains('audio')) {
            candidates.add(map);
          }
        }
      }
    }
    if (candidates.isEmpty) {
      // Fall back to formatStreams if present.
      final formats = data['formatStreams'];
      if (formats is List) {
        for (final entry in formats) {
          if (entry is Map) {
            final map = entry.cast<String, dynamic>();
            final type = (map['type'] ?? '').toString().toLowerCase();
            if (type.startsWith('audio/') || type.contains('audio')) {
              candidates.add(map);
            }
          }
        }
      }
    }
    if (candidates.isEmpty) return null;
    candidates.sort((a, b) {
      final prefA = _containerPref(_containerOf(a));
      final prefB = _containerPref(_containerOf(b));
      if (prefA != prefB) return prefA.compareTo(prefB);
      final bitA = (a['bitrate'] as num?)?.toInt() ?? 0;
      final bitB = (b['bitrate'] as num?)?.toInt() ?? 0;
      return bitB.compareTo(bitA);
    });
    final url = candidates.first['url']?.toString();
    if (url == null || url.isEmpty) return null;
    return Uri.tryParse(url);
  }

  static String _base(Uri base) {
    var value = base.toString();
    while (value.endsWith('/')) {
      value = value.substring(0, value.length - 1);
    }
    return value;
  }

  static String _containerOf(Map<String, dynamic> stream) {
    final mime = (stream['type'] ?? stream['mimeType'] ?? '')
        .toString()
        .toLowerCase();
    if (mime.contains('mp4') || mime.contains('m4a')) return 'm4a';
    if (mime.contains('opus')) return 'opus';
    if (mime.contains('webm')) return 'webm';
    return mime;
  }

  static int _containerPref(String container) {
    switch (container) {
      case 'm4a':
        return 0;
      case 'opus':
        return 1;
      case 'webm':
        return 2;
      default:
        return 3;
    }
  }
}
