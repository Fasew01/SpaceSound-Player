import 'dart:async';

import 'package:dio/dio.dart';
import 'package:spacesound/core/audio/audio_engine.dart';
import 'package:spacesound/core/config/network_limits.dart';
import 'package:spacesound/features/my_space/domain/match_score.dart'
    show isNonMusicTrack;
import 'package:spacesound/features/sources/models/artwork_url.dart';
import 'package:spacesound/features/sources/models/source_track.dart';
import 'package:spacesound/features/sources/music_source.dart';
import 'package:spacesound/features/sources/stream_probe.dart';

/// Music source backed by the public Piped API.
///
/// Searches with `/search?q=...&filter=music_songs` and resolves a playable
/// audio-only stream through `/streams/{videoId}`, picking the best
/// `m4a`/`opus`/`webm` stream. Several mirror instances are tried in order.
final class PipedSource implements MusicSource {
  /// Creates the source. [instances] are tried in order; [baseUri] is a
  /// convenience for a single instance.
  PipedSource({required this.dio, Uri? baseUri, List<Uri>? instances, this.log})
    : instances =
          instances ?? (baseUri != null ? <Uri>[baseUri] : const <Uri>[]);

  /// HTTP client.
  final Dio dio;

  /// Mirror instances to try.
  final List<Uri> instances;

  /// Fastest working instance from the last resolve, tried first next time.
  Uri? _preferred;

  /// Optional log sink for mirror failures.
  final void Function(String message)? log;

  /// Instances that answered with a server error (HTTP 5xx) are skipped for
  /// [NetworkLimits.breakerCooldown] instead of being hit by every request.
  final Map<String, DateTime> _coolingUntil = <String, DateTime>{};

  static String _hostKey(Uri base) => base.host.toLowerCase();

  bool _isCooling(Uri base) {
    final key = _hostKey(base);
    final until = _coolingUntil[key];
    if (until == null) return false;
    if (!DateTime.now().isBefore(until)) {
      _coolingUntil.remove(key);
      return false;
    }
    return true;
  }

  void _markCooling(Uri base, Object error) {
    final key = _hostKey(base);
    if (!_isServerFailure(error)) return;
    if (_coolingUntil.containsKey(key) && _isCooling(base)) return;
    _coolingUntil[key] = DateTime.now().add(NetworkLimits.breakerCooldown);
    log?.call('piped ${base.host} cooling down after server error');
  }

  static bool _isServerFailure(Object error) {
    if (error is! DioException) return false;
    switch (error.type) {
      case DioExceptionType.badResponse:
        final status = error.response?.statusCode ?? 0;
        return status >= 500;
      case DioExceptionType.connectionTimeout:
      case DioExceptionType.receiveTimeout:
      case DioExceptionType.sendTimeout:
        return true;
      default:
        return false;
    }
  }

  Future<Response<dynamic>> _get(
    Uri base,
    String path, {
    Map<String, dynamic>? queryParameters,
    CancelToken? cancelToken,
  }) async {
    if (_isCooling(base)) {
      throw StateError('Piped ${base.host} is cooling down');
    }
    try {
      return await dio.get<dynamic>(
        '${_base(base)}$path',
        queryParameters: queryParameters,
        cancelToken: cancelToken,
      );
    } catch (error) {
      _markCooling(base, error);
      rethrow;
    }
  }

  @override
  Future<List<SourceTrack>> searchTracks(
    String query, {
    int limit = 25,
    int offset = 0,
    CancelToken? cancelToken,
  }) async {
    Object? lastError;
    for (final base in instances) {
      if (_isCooling(base)) continue;
      try {
        final tracks = await _searchOne(base, query, limit, cancelToken);
        if (tracks.isNotEmpty) return tracks;
      } catch (error) {
        lastError = error;
        log?.call('piped search ${base.host} failed: $error');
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
    final response = await _get(
      base,
      '/search',
      queryParameters: {'q': query, 'filter': 'music_songs'},
      cancelToken: cancelToken,
    );
    final data = response.data;
    final items = data is Map<String, dynamic>
        ? (data['items'] as List? ?? const <dynamic>[])
        : (data is List ? data : const <dynamic>[]);
    final out = <SourceTrack>[];
    for (final raw in items) {
      if (raw is! Map) continue;
      final track = _trackFromItem(raw.cast<String, dynamic>());
      if (track == null) continue;
      out.add(track);
      if (out.length >= limit) break;
    }
    return out;
  }

  /// Loads the `relatedStreams` graph of [videoId] from the first answering
  /// Piped mirror. Used as the first recommendation cascade after InnerTube.
  Future<List<SourceTrack>> fetchRelated(
    String videoId, {
    int limit = 25,
  }) async {
    if (videoId.isEmpty || instances.isEmpty) return const <SourceTrack>[];
    Object? lastError;
    for (final base in instances) {
      if (_isCooling(base)) continue;
      try {
        final tracks = await _relatedOne(base, videoId, limit);
        if (tracks.isNotEmpty) return tracks;
      } catch (error) {
        lastError = error;
        log?.call('piped related ${base.host} failed: $error');
      }
    }
    if (lastError != null) {
      log?.call('piped related exhausted for $videoId: $lastError');
    }
    return const <SourceTrack>[];
  }

  Future<List<SourceTrack>> _relatedOne(
    Uri base,
    String videoId,
    int limit,
  ) async {
    final response = await _get(base, '/streams/$videoId');
    final data = response.data;
    if (data is! Map) return const <SourceTrack>[];
    final related = data['relatedStreams'];
    if (related is! List) return const <SourceTrack>[];
    final out = <SourceTrack>[];
    for (final raw in related) {
      if (raw is! Map) continue;
      final track = _trackFromItem(raw.cast<String, dynamic>());
      if (track == null) continue;
      if (!_relatedCandidateAllowed(track)) continue;
      out.add(track);
      if (out.length >= limit) break;
    }
    return out;
  }

  /// Chains `relatedStreams` from several liked/played seeds with id dedupe
  /// and long-mix filtering.
  Future<List<SourceTrack>> fetchRelatedChain(
    List<String> videoIds, {
    int limit = 25,
  }) async {
    if (instances.isEmpty || videoIds.isEmpty) return const <SourceTrack>[];
    final out = <SourceTrack>[];
    final seen = <String>{};
    for (final videoId in videoIds) {
      if (videoId.trim().isEmpty) continue;
      if (out.length >= limit) break;
      try {
        final tracks = await fetchRelated(
          videoId,
          limit: (limit - out.length).clamp(1, limit),
        );
        for (final track in tracks) {
          if (seen.add(track.id)) out.add(track);
          if (out.length >= limit) break;
        }
      } catch (error) {
        log?.call('piped related chain $videoId failed: $error');
      }
    }
    return out;
  }

  /// Drops DJ sets, podcasts and long mixes from the related graph.
  static bool _relatedCandidateAllowed(SourceTrack track) {
    if (isNonMusicTrack(track)) return false;
    final duration = track.duration;
    if (duration != null && duration > const Duration(minutes: 12)) {
      return false;
    }
    final text = '${track.title} ${track.artist}'.toLowerCase();
    if (RegExp(
      r'\b(dj\s*set|live\s*set|podcast|mixtape|full\s*album|megamix)\b',
    ).hasMatch(text)) {
      return false;
    }
    return true;
  }

  SourceTrack? _trackFromItem(Map<String, dynamic> map) {
    final url = map['url']?.toString() ?? '';
    final videoId = _videoIdFromUrl(url);
    if (videoId == null) return null;
    final title = map['title']?.toString() ?? '';
    if (title.isEmpty) return null;
    final uploader =
        (map['uploaderName'] ?? map['uploader'] ?? map['author'])?.toString() ??
        '';
    final durationRaw = map['duration'];
    final seconds = durationRaw is num
        ? durationRaw.toInt()
        : int.tryParse('$durationRaw') ?? 0;
    final thumb = map['thumbnail']?.toString();
    return SourceTrack(
      source: 'youtube',
      id: videoId,
      title: title,
      artist: uploader,
      duration: Duration(seconds: seconds),
      artworkUrl: upgradeYouTubeThumbnail(thumb, videoId: videoId),
      isPreview: false,
    );
  }

  @override
  Future<Uri> resolveStream(TrackRef ref) async {
    if (instances.isEmpty) {
      throw StateError('Piped: no instances configured');
    }
    // Race all mirrors at once; the first valid stream wins. The winner is
    // cached and tried first on the next resolve.
    final ordered = <Uri>[
      if (_preferred != null &&
          instances.contains(_preferred) &&
          !_isCooling(_preferred!))
        _preferred!,
      ...instances.where((uri) => uri != _preferred && !_isCooling(uri)),
    ];
    if (ordered.isEmpty) {
      throw StateError('Piped: every instance is cooling down');
    }
    final completer = Completer<Uri>();
    Object? lastError;
    var pending = ordered.length;

    Future<void> attempt(Uri base) async {
      try {
        final uri = await _resolveOne(
          base,
          ref.sourceId,
        ).timeout(NetworkLimits.routeTimeout);
        if (uri == null) {
          throw StateError('Piped returned no audio for ${ref.sourceId}');
        }
        if (!await StreamProbe.isPlayable(
          dio,
          uri,
          timeout: NetworkLimits.routeTimeout,
          requireAudio: true,
        )) {
          throw StateError('Piped stream is not playable');
        }
        _preferred = base;
        if (!completer.isCompleted) completer.complete(uri);
      } catch (error) {
        lastError ??= error;
        log?.call('piped resolve ${base.host} failed: $error');
        pending--;
        if (pending == 0 && !completer.isCompleted) {
          completer.completeError(
            lastError ??
                StateError('Piped: no instance could resolve ${ref.sourceId}'),
          );
        }
      }
    }

    for (final base in ordered) {
      unawaited(attempt(base));
    }
    return completer.future;
  }

  Future<Uri?> _resolveOne(Uri base, String videoId) async {
    final response = await _get(base, '/streams/$videoId');
    final data = response.data;
    if (data is! Map<String, dynamic>) return null;
    final audioStreams = data['audioStreams'];
    if (audioStreams is! List || audioStreams.isEmpty) return null;
    final candidates = audioStreams
        .whereType<Map>()
        .map((entry) => entry.cast<String, dynamic>())
        .toList();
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

  static String? _videoIdFromUrl(String url) {
    if (url.isEmpty) return null;
    final uri = Uri.tryParse(url);
    if (uri != null) {
      final v = uri.queryParameters['v'];
      if (v != null && v.isNotEmpty) return v;
      final segments = uri.pathSegments;
      if (segments.isNotEmpty) {
        final last = segments.last;
        if (last.isNotEmpty && !last.contains('.')) return last;
      }
    }
    final match = RegExp(r'[?&]v=([^&]+)').firstMatch(url);
    if (match != null) return match.group(1);
    return null;
  }

  static String _containerOf(Map<String, dynamic> stream) {
    final mime = (stream['mimeType'] ?? stream['type'] ?? '')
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
