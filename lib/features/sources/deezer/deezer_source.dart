import 'package:dio/dio.dart';
import 'package:spacesound/core/audio/audio_engine.dart';
import 'package:spacesound/core/config/network_limits.dart';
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

  final Map<String, int?> _genreIdCache = <String, int?>{};

  /// Ordered Genre keys used by the app mapped to Deezer genre search terms.
  static const Map<String, List<String>> _genreAliases = <String, List<String>>{
    'pop': ['pop'],
    'rock': ['rock'],
    'rap': ['rap', 'hip hop'],
    'electronic': ['electro', 'electronic', 'dance'],
    'phonk': ['rap', 'hip hop', 'electro'],
    'indie': ['alternative', 'indie'],
    'metal': ['metal'],
    'lofi': ['chillout', 'electro'],
    'classical': ['classical', 'soundtrack'],
    'rnb': ['rnb', 'soul'],
  };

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

  /// Builds recommendations for [artist]: the seed artist's top tracks,
  /// related artist graph, artist radio and genre radio.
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

    await _addArtistTop(artistId, addAll, seen, limit: 10);
    // Native radio endpoints (`/artist/{id}/radio` and `/radio/{id}/tracks`).
    await _addEndpointTracks('/radio/$artistId/tracks', addAll, limit: 8);
    await _addEndpointTracks('/artist/$artistId/radio', addAll, limit: 8);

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
        await _addArtistTop('$id', addAll, seen, limit: 10);
      }
    }

    // Genre artists graph: fetch a radio mix for the seed artist's genre when
    // one of the onboarding genres matches the artist's top track metadata.
    if (out.length < limit) {
      final genre = _genreFromTracks(out);
      if (genre != null) {
        final fromGenre = await recommendForGenre(
          genre,
          limit: limit - out.length,
          skipIds: seen,
        );
        addAll(fromGenre);
      }
    }
    return out.length > limit ? out.sublist(0, limit) : out;
  }

  /// Builds a genre radio mix from `/genre/{id}/artists`, each artist's top
  /// tracks and `/radio/{id}/tracks`.
  Future<List<SourceTrack>> recommendForGenre(
    String genre, {
    int limit = 25,
    Set<String> skipIds = const <String>{},
  }) async {
    final genreId = await resolveGenreId(genre);
    if (genreId == null) return const <SourceTrack>[];
    final out = <SourceTrack>[];
    final seen = <String>{...skipIds};
    void addAll(List<SourceTrack> tracks) {
      for (final track in tracks) {
        if (out.length >= limit) return;
        if (seen.add(track.id)) out.add(track);
      }
    }

    await _addEndpointTracks('/radio/$genreId/tracks', addAll, limit: limit);

    final artists = await _get(
      '/genre/$genreId/artists',
      queryParameters: {'limit': 5},
    );
    final list = artists?['data'];
    if (list is List) {
      var tried = 0;
      for (final raw in list) {
        if (raw is! Map || out.length >= limit || tried >= 4) break;
        final id = raw['id'];
        if (id == null) continue;
        tried++;
        await _addArtistTop('$id', addAll, seen, limit: 5);
      }
    }
    return out.length > limit ? out.sublist(0, limit) : out;
  }

  /// Resolves a Deezer genre id for an app genre key or free-form label.
  Future<int?> resolveGenreId(String genre) async {
    final key = genre.trim().toLowerCase();
    if (key.isEmpty) return null;
    if (_genreIdCache.containsKey(key)) return _genreIdCache[key];
    final aliases = _genreAliases[key] ?? <String>[key];
    final data = await _get('/genre');
    final list = data?['data'];
    if (list is! List) {
      _genreIdCache[key] = null;
      return null;
    }
    int? found;
    for (final alias in aliases) {
      for (final raw in list) {
        if (raw is! Map) continue;
        final name = (raw['name']?.toString() ?? '').toLowerCase();
        if (name == alias || name.contains(alias)) {
          final id = raw['id'];
          if (id is num) {
            found = id.toInt();
            break;
          }
        }
      }
      if (found != null) break;
    }
    _genreIdCache[key] = found;
    return found;
  }

  Future<void> _addArtistTop(
    String artistId,
    void Function(List<SourceTrack>) addAll,
    Set<String> seen, {
    required int limit,
  }) async {
    final response = await _get(
      '/artist/$artistId/top',
      queryParameters: {'limit': limit},
    );
    final list = response?['data'];
    if (list is! List) return;
    final tracks = _parseTracks(list, limit: limit);
    addAll([
      for (final track in tracks)
        if (!seen.contains(track.id)) track,
    ]);
  }

  Future<void> _addEndpointTracks(
    String path,
    void Function(List<SourceTrack>) addAll, {
    required int limit,
  }) async {
    final response = await _get(path, queryParameters: {'limit': limit});
    final list = response?['data'];
    if (list is! List) return;
    addAll(_parseTracks(list, limit: limit));
  }

  String? _genreFromTracks(List<SourceTrack> tracks) {
    for (final track in tracks) {
      final text = track.searchableText;
      for (final key in _genreAliases.keys) {
        final aliases = _genreAliases[key]!;
        if (aliases.any(text.contains)) return key;
      }
    }
    return null;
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
