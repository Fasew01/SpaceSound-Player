import 'package:dio/dio.dart';
import 'package:spacesound/core/audio/audio_engine.dart';
import 'package:spacesound/features/my_space/domain/track_fingerprint.dart';
import 'package:spacesound/features/sources/models/source_track.dart';
import 'package:spacesound/features/sources/music_source.dart';

/// Public Deezer API client used for the recommendation graph fallback.
///
/// Deezer is metadata-only here: its graph (`artist/{id}/related` plus
/// `artist/{id}/top`) supplies related tracks when InnerTube is unavailable.
/// Playback resolves the returned tracks through the regular metadata-match
/// audio fallbacks (SoundCloud / RusMp3 / Audius).
final class DeezerSource implements MusicSource {
  /// Creates the source.
  DeezerSource({required this.dio, this.log});

  static const String _base = 'https://api.deezer.com';

  /// HTTP client.
  final Dio dio;

  /// Optional log sink.
  final void Function(String message)? log;

  @override
  Future<List<SourceTrack>> searchTracks(
    String query, {
    int limit = 25,
    int offset = 0,
    CancelToken? cancelToken,
  }) async {
    final trimmed = query.trim();
    if (trimmed.isEmpty) return const <SourceTrack>[];
    final data = await _get(
      '/search',
      queryParameters: {
        'q': trimmed,
        'limit': limit,
        if (offset > 0) 'index': offset,
      },
      cancelToken: cancelToken,
    );
    final list = data?['data'];
    if (list is! List) return const <SourceTrack>[];
    return _parseTracks(list, limit: limit);
  }

  /// Loads Deezer's global top tracks for a cold start.
  Future<List<SourceTrack>> fetchChart({int limit = 25}) async {
    final data = await _get(
      '/chart/0/tracks',
      queryParameters: {'limit': limit},
    );
    final list = data?['data'];
    if (list is! List) return const <SourceTrack>[];
    return _parseTracks(list, limit: limit);
  }

  /// Builds recommendations for [artist]: the seed artist's top tracks plus
  /// tracks from the related artists graph.
  Future<List<SourceTrack>> recommendForArtist(
    String artist, {
    int limit = 25,
  }) async {
    final name = artist.trim();
    if (name.isEmpty) return const <SourceTrack>[];
    final artistId = await _resolveArtistId(name);
    if (artistId == null) return const <SourceTrack>[];
    final out = <SourceTrack>[];
    final seen = <String>{};
    void addAll(List<SourceTrack> tracks) {
      for (final track in tracks) {
        if (out.length >= limit) return;
        if (seen.add(track.id)) out.add(track);
      }
    }

    final top = await _get(
      '/artist/$artistId/top',
      queryParameters: {'limit': 10},
    );
    final topList = top?['data'];
    if (topList is List) addAll(_parseTracks(topList, limit: 10));

    final related = await _get(
      '/artist/$artistId/related',
      queryParameters: {'limit': 5},
    );
    final relatedList = related?['data'];
    if (relatedList is List) {
      var tried = 0;
      for (final raw in relatedList) {
        if (raw is! Map || out.length >= limit || tried >= 3) break;
        final id = raw['id'];
        if (id == null) continue;
        tried++;
        final artistTop = await _get(
          '/artist/$id/top',
          queryParameters: {'limit': 10},
        );
        final list = artistTop?['data'];
        if (list is List) {
          addAll(_parseTracks(list, limit: 10));
        }
      }
    }
    return out.length > limit ? out.sublist(0, limit) : out;
  }

  Future<String?> _resolveArtistId(String name) async {
    final data = await _get(
      '/search/artist',
      queryParameters: {'q': name, 'limit': 5},
    );
    final list = data?['data'];
    if (list is! List) return null;
    final wanted = normalizeForMatch(name);
    String? fallback;
    for (final raw in list) {
      if (raw is! Map) continue;
      final id = raw['id']?.toString();
      if (id == null || id.isEmpty) continue;
      final candidate = raw['name']?.toString() ?? '';
      if (normalizeForMatch(candidate) == wanted) return id;
      fallback ??= id;
    }
    return fallback;
  }

  List<SourceTrack> _parseTracks(List<dynamic> list, {required int limit}) {
    final out = <SourceTrack>[];
    for (final raw in list) {
      if (raw is! Map) continue;
      final track = _parseTrack(raw.cast<String, dynamic>());
      if (track == null) continue;
      out.add(track);
      if (out.length >= limit) break;
    }
    return out;
  }

  SourceTrack? _parseTrack(Map<String, dynamic> map) {
    final id = map['id']?.toString() ?? '';
    final title = map['title']?.toString().trim() ?? '';
    if (id.isEmpty || title.isEmpty) return null;
    final artistNode = map['artist'];
    final artist = artistNode is Map
        ? (artistNode['name']?.toString() ?? '')
        : '';
    final albumNode = map['album'];
    final album = albumNode is Map ? albumNode['title']?.toString() : null;
    final durationRaw = map['duration'];
    final seconds = durationRaw is num
        ? durationRaw.toInt()
        : int.tryParse('$durationRaw') ?? 0;
    final artwork =
        (map['cover_xl'] ??
                map['cover_big'] ??
                map['cover_medium'] ??
                map['cover'])
            ?.toString();
    final rankRaw = map['rank'];
    final rank = rankRaw is num
        ? rankRaw.toInt()
        : int.tryParse('$rankRaw') ?? 0;
    return SourceTrack(
      source: 'deezer',
      id: id,
      title: title,
      artist: artist,
      album: album,
      duration: seconds > 0 ? Duration(seconds: seconds) : null,
      artworkUrl: artwork,
      playCount: rank > 0 ? rank : null,
    );
  }

  Future<Map<String, dynamic>?> _get(
    String path, {
    Map<String, dynamic>? queryParameters,
    CancelToken? cancelToken,
  }) async {
    try {
      final response = await dio.get<dynamic>(
        '$_base$path',
        queryParameters: queryParameters,
        cancelToken: cancelToken,
      );
      final data = response.data;
      if (data is Map<String, dynamic>) return data;
      if (data is Map) return data.cast<String, dynamic>();
      return null;
    } catch (error) {
      log?.call('deezer $path failed: $error');
      return null;
    }
  }

  @override
  Future<Uri> resolveStream(TrackRef ref) async {
    throw StateError('Deezer is a metadata-only recommendation source');
  }
}
