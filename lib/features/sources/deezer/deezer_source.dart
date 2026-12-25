import 'package:dio/dio.dart';
import 'package:spacesound/core/audio/audio_engine.dart';
import 'package:spacesound/core/config/network_limits.dart';
import 'package:spacesound/features/my_space/domain/track_fingerprint.dart';
import 'package:spacesound/features/sources/models/source_track.dart';
import 'package:spacesound/features/sources/music_source.dart';

/// Public Deezer API client used for the recommendation artist graph.
///
/// Deezer is metadata-only here: its graph (`artist/{id}/top` and
/// `artist/{id}/related`) supplies top/related tracks. Playback resolves the
/// returned tracks through the regular metadata-match audio fallbacks
/// (SoundCloud / RusMp3 / Audius).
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

  /// Loads the top [limit] tracks of [artist] (default 3 for cold start).
  ///
  /// This is the only cold-start loader: zero-signal profiles are seeded
  /// strictly from `/artist/{id}/top?limit=3` of onboarding artists.
  Future<List<SourceTrack>> fetchArtistTopTracks(
    String artist, {
    int limit = 3,
  }) async {
    final name = artist.trim();
    if (name.isEmpty) return const <SourceTrack>[];
    final artistId = await _resolveArtistId(name);
    if (artistId == null) return const <SourceTrack>[];
    return _fetchArtistTop(artistId, limit: limit);
  }

  /// Builds recommendations for [artist] strictly from the artist graph.
  ///
  /// First hop: the seed artist's top tracks. Second hop: `/related` artists'
  /// top tracks, plus a further `/related` hop from the most relevant similar
  /// artists. No radio endpoint and no genre/tag text search is used.
  Future<List<SourceTrack>> recommendForArtist(
    String artist, {
    int limit = 25,
  }) async {
    final name = artist.trim();
    if (name.isEmpty) return const <SourceTrack>[];
    final artistId = await _resolveArtistId(name);
    if (artistId == null) return const <SourceTrack>[];
    final out = <SourceTrack>[];
    final seenTrackIds = <String>{};
    final seenArtistIds = <String>{artistId};
    void addAll(List<SourceTrack> tracks) {
      for (final track in tracks) {
        if (out.length >= limit) return;
        if (seenTrackIds.add(track.id)) out.add(track);
      }
    }

    Future<List<String>> relatedIds(String id, {int max = 8}) async {
      final related = await _get(
        '/artist/$id/related',
        queryParameters: {'limit': max},
      );
      final list = related?['data'];
      if (list is! List) return const <String>[];
      return <String>[
        for (final raw in list)
          if (raw is Map && raw['id'] != null) '${raw['id']}',
      ].take(max).toList(growable: false);
    }

    // First hop: seed artist's own top tracks.
    addAll(await _fetchArtistTop(artistId, limit: 8));

    // Second hop: related artists' top tracks.
    final related = await relatedIds(artistId, max: 8);
    final firstRelated = <String>[
      for (final id in related)
        if (seenArtistIds.add(id)) id,
    ].take(6).toList(growable: false);
    final firstTops = await Future.wait(<Future<List<SourceTrack>>>[
      for (final id in firstRelated) _fetchArtistTop(id, limit: 5),
    ]);
    for (final tracks in firstTops) {
      addAll(tracks);
    }

    // Third hop: related artists of the most relevant similar artists.
    if (out.length < limit) {
      final furtherSources = firstRelated.take(2).toList(growable: false);
      final nested = await Future.wait(<Future<List<String>>>[
        for (final id in furtherSources) relatedIds(id, max: 4),
      ]);
      final nextIds = <String>[];
      for (final ids in nested) {
        for (final id in ids) {
          if (seenArtistIds.add(id)) nextIds.add(id);
        }
      }
      final nextTops = await Future.wait(<Future<List<SourceTrack>>>[
        for (final id in nextIds.take(6)) _fetchArtistTop(id, limit: 3),
      ]);
      for (final tracks in nextTops) {
        addAll(tracks);
      }
    }
    return out.length > limit ? out.sublist(0, limit) : out;
  }

  Future<List<SourceTrack>> _fetchArtistTop(
    String artistId, {
    required int limit,
  }) async {
    final response = await _get(
      '/artist/$artistId/top',
      queryParameters: {'limit': limit},
    );
    final list = response?['data'];
    if (list is! List) return const <SourceTrack>[];
    return _parseTracks(list, limit: limit);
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
        options: Options(
          connectTimeout: NetworkLimits.sourceConnectTimeout,
          receiveTimeout: NetworkLimits.sourceConnectTimeout,
        ),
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
