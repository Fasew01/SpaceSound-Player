import 'package:dio/dio.dart';
import 'package:spacesound/features/my_space/domain/track_fingerprint.dart';
import 'package:spacesound/features/sources/models/source_track.dart';

/// An official release entry from iTunes Search or the Deezer API.
final class ReleaseMatch {
  /// Creates a metadata match.
  const ReleaseMatch({
    required this.source,
    required this.title,
    required this.artist,
    this.album,
    this.duration,
    this.artworkUrl,
    this.trackId,
    this.isrc,
    this.releaseDate,
  });

  /// Catalogue name: `itunes` or `deezer`.
  final String source;

  /// Official track title.
  final String title;

  /// Official artist name.
  final String artist;

  /// Album title, when known.
  final String? album;

  /// Official track length, when known.
  final Duration? duration;

  /// High-resolution cover URL, when known.
  final String? artworkUrl;

  /// Catalogue track id, when known.
  final String? trackId;

  /// International Standard Recording Code, when known.
  final String? isrc;

  /// Official release date, when the catalogue reports it.
  final DateTime? releaseDate;

  /// `true` when the release is recent enough to count as fresh in Discover.
  bool isFreshRelease({
    DateTime? now,
    Duration maxAge = const Duration(days: 730),
  }) {
    final released = releaseDate;
    if (released == null) return false;
    final reference = now ?? DateTime.now();
    final age = reference.difference(released);
    // A date slightly in the future (timezone / pre-order) is still fresh;
    // a date years ahead is bogus.
    return age <= maxAge && age >= const Duration(days: -45);
  }

  /// Seconds between the official length and [track] length.
  int? durationDeltaSeconds(SourceTrack track) {
    final official = duration;
    final actual = track.duration;
    if (official == null || actual == null) return null;
    return (official.inSeconds - actual.inSeconds).abs();
  }

  /// `true` when this entry describes [track].
  bool matchesTrack(SourceTrack track) {
    final officialTitle = normalizeForMatch(title);
    final officialArtist = normalizeForMatch(artist);
    final iconTitle = normalizeForMatch(track.title);
    final iconArtist = normalizeForMatch(track.artist);
    final titleMatches =
        titlesSimilar(officialTitle, iconTitle) ||
        (iconTitle.contains(officialTitle) && officialTitle.length >= 4);
    if (!titleMatches) return false;
    final artistMatches =
        artistsSimilar(officialArtist, iconArtist) ||
        officialArtist.contains(iconArtist) ||
        iconArtist.contains(officialArtist) ||
        iconArtist.isEmpty ||
        _genericArtist(iconArtist);
    if (!artistMatches) return false;
    return true;
  }

  static bool _genericArtist(String artist) =>
      artist == 'youtube music' ||
      artist == 'youtube' ||
      artist == 'unknown' ||
      artist == 'unknown artist';
}

/// Kind of a catalogue release: a full album or a single / EP.
enum ArtistReleaseKind {
  /// Full-length album.
  album,

  /// Single or EP.
  single,
}

/// One album or release of an artist from a public catalogue.
final class ArtistRelease {
  /// Creates a release entry.
  const ArtistRelease({
    required this.title,
    required this.artist,
    required this.source,
    this.kind = ArtistReleaseKind.album,
    this.artworkUrl,
    this.releaseDate,
    this.id,
  });

  /// Album or release title.
  final String title;

  /// Artist name.
  final String artist;

  /// Catalogue name: `itunes` or `deezer`.
  final String source;

  /// Album or single / EP.
  final ArtistReleaseKind kind;

  /// Cover URL, when known.
  final String? artworkUrl;

  /// Release date, when known.
  final DateTime? releaseDate;

  /// Catalogue collection id, when known.
  final String? id;
}

/// Normalises a release title for de-duplication across catalogues.
///
/// Drops ` - Single` / ` - EP` suffixes, extra bracket remarks and case
/// differences, so the same release from iTunes and Deezer merges once.
String normalizeReleaseTitle(String value) {
  var text = value.toLowerCase().replaceAll('ё', 'е').trim();
  text = text.replaceAll(
    RegExp(r'\s*[-–—]\s*(?:single|ep|album)\s*$', caseSensitive: false),
    '',
  );
  text = text.replaceAll(
    RegExp(r'\s*[\(\[\{]\s*(?:single|ep)\s*[\)\]\}]\s*$', caseSensitive: false),
    '',
  );
  text = text.replaceAll(RegExp(r'[\(\[\{][^\)\]\}]*[\)\]\}]'), ' ');
  text = text.replaceAll(RegExp(r'[^a-zа-я0-9]+'), ' ').trim();
  return text.replaceAll(RegExp(r'\s+'), ' ');
}

/// One track of an official catalogue release (iTunes lookup / Deezer album).
final class ReleaseTrack {
  /// Creates a catalogue track.
  const ReleaseTrack({
    required this.source,
    required this.id,
    required this.title,
    required this.artist,
    this.album,
    this.duration,
    this.artworkUrl,
    this.trackNumber,
  });

  /// Catalogue name: `itunes` or `deezer`.
  final String source;

  /// Catalogue track id, when known.
  final String id;

  /// Official track title.
  final String title;

  /// Official artist name.
  final String artist;

  /// Release title, when known.
  final String? album;

  /// Official track length, when known.
  final Duration? duration;

  /// High-resolution cover URL, when known.
  final String? artworkUrl;

  /// Track position inside the release, when known.
  final int? trackNumber;
}

/// Classifies a catalogue release by its type, track count and title.
ArtistReleaseKind classifyReleaseKind({
  String? type,
  int? trackCount,
  String title = '',
}) {
  final lowerType = (type ?? '').trim().toLowerCase();
  if (lowerType.contains('single') || lowerType == 'ep') {
    return ArtistReleaseKind.single;
  }
  final lowerTitle = title.trim().toLowerCase();
  if (RegExp(r'\s[-–—]\s*(?:single|ep)\b').hasMatch(lowerTitle) ||
      RegExp(r'[\s\(\[]ep[\)\]]?$').hasMatch(lowerTitle)) {
    return ArtistReleaseKind.single;
  }
  if (trackCount != null && trackCount > 0) {
    return trackCount <= 6 ? ArtistReleaseKind.single : ArtistReleaseKind.album;
  }
  return ArtistReleaseKind.album;
}

/// Looks up tracks in the official iTunes Search and Deezer catalogues.
///
/// Results are cached by fingerprint so a candidate that appears in several
/// queries is checked only once. Every network error is swallowed and logged:
/// metadata is an improvement to the ranking, never a hard dependency.
final class ReleaseMetadataClient {
  /// Creates the client.
  ReleaseMetadataClient({
    required this.dio,
    this.ttl = const Duration(hours: 6),
    this.timeout = const Duration(seconds: 3),
    this.log,
    DateTime Function()? clock,
  }) : _clock = clock ?? DateTime.now;

  /// HTTP client.
  final Dio dio;

  /// How long a lookup result stays cached.
  final Duration ttl;

  /// Network timeout for one catalogue request.
  final Duration timeout;

  /// Optional log sink (no secrets are passed here).
  final void Function(String message)? log;

  final DateTime Function() _clock;
  final Map<String, _CachedRelease> _cache = <String, _CachedRelease>{};
  final Map<String, Future<ReleaseMatch?>> _inFlight =
      <String, Future<ReleaseMatch?>>{};

  /// Returns the cached result for [track] without touching the network.
  ///
  /// [hit] is `false` when the track still needs a lookup. A cached "no
  /// match" has `hit: true` and `match: null`.
  ({ReleaseMatch? match, bool hit}) checkCache(SourceTrack track) {
    final key = trackFingerprint(track);
    final cached = _cache[key];
    if (cached == null || _clock().difference(cached.at) >= ttl) {
      return (match: null, hit: false);
    }
    return (match: cached.match, hit: true);
  }

  /// Cached high-resolution cover for [track], if a lookup already found one.
  String? cachedArtworkFor(SourceTrack track) {
    final match = checkCache(track).match;
    final artwork = match?.artworkUrl;
    if (artwork == null || artwork.isEmpty) return null;
    return isHdArtworkUrl(artwork) ? artwork : null;
  }

  /// Upgrades [track] with a cached official HD cover when the source only
  /// provides a low-resolution preview. Never blocks on the network.
  SourceTrack upgradeArtwork(SourceTrack track) {
    final hd = cachedArtworkFor(track);
    if (hd == null) return track;
    if (!isLowResArtworkUrl(track.artworkUrl) &&
        (track.artworkUrl ?? '').isNotEmpty) {
      return track;
    }
    return track.copyWith(artworkUrl: hd);
  }

  /// Returns the best official match for [track], or `null` when none exists.
  Future<ReleaseMatch?> lookup(SourceTrack track) {
    final key = trackFingerprint(track);
    final cached = _cache[key];
    if (cached != null && _clock().difference(cached.at) < ttl) {
      return Future<ReleaseMatch?>.value(cached.match);
    }
    final running = _inFlight[key];
    if (running != null) return running;
    if (_cache.length > 256) {
      _cache.removeWhere((_, entry) => _clock().difference(entry.at) >= ttl);
      if (_cache.length > 256) _cache.remove(_cache.keys.first);
    }
    final future = _lookupAndCache(key, track);
    _inFlight[key] = future;
    return future.whenComplete(() {
      if (identical(_inFlight[key], future)) _inFlight.remove(key)?.ignore();
    });
  }

  Future<ReleaseMatch?> _lookupAndCache(String key, SourceTrack track) async {
    try {
      final match = await _lookupNetwork(track);
      _cache[key] = _CachedRelease(match: match, at: _clock());
      return match;
    } finally {
      _inFlight.remove(key)?.ignore();
    }
  }

  Future<ReleaseMatch?> _lookupNetwork(SourceTrack track) async {
    final artist = track.artist.trim();
    final title = track.title.trim();
    if (title.isEmpty) return null;
    final term =
        track.artist.trim().isEmpty ||
            ReleaseMatch._genericArtist(normalizeForMatch(artist))
        ? title
        : '$artist $title';

    final itunes = await _lookupItunes(term, track);
    if (itunes != null) return itunes;
    return _lookupDeezer(term, track);
  }

  Future<ReleaseMatch?> _lookupItunes(String term, SourceTrack track) async {
    try {
      final response = await dio
          .get<dynamic>(
            'https://itunes.apple.com/search',
            queryParameters: {
              'term': term,
              'media': 'music',
              'entity': 'song',
              'limit': '5',
            },
            options: Options(
              responseType: ResponseType.json,
              receiveTimeout: timeout,
              sendTimeout: timeout,
            ),
          )
          .timeout(timeout);
      final data = response.data;
      if (data is! Map) return null;
      final rawResults = data['results'];
      if (rawResults is! List) return null;
      final candidates = <ReleaseMatch>[];
      for (final raw in rawResults) {
        if (raw is! Map) continue;
        final map = raw.cast<String, dynamic>();
        final title = map['trackName']?.toString() ?? '';
        final artist = map['artistName']?.toString() ?? '';
        if (title.isEmpty || artist.isEmpty) continue;
        final millis = map['trackTimeMillis'];
        final artwork = map['artworkUrl100']?.toString();
        final releasedRaw = map['releaseDate']?.toString();
        candidates.add(
          ReleaseMatch(
            source: 'itunes',
            title: title,
            artist: artist,
            album: map['collectionName']?.toString(),
            duration: millis is num
                ? Duration(milliseconds: millis.toInt())
                : null,
            artworkUrl: artwork?.replaceAll('100x100bb', '600x600bb'),
            trackId: map['trackId']?.toString(),
            isrc: map['isrc']?.toString(),
            releaseDate: releasedRaw == null
                ? null
                : DateTime.tryParse(releasedRaw),
          ),
        );
      }
      return pickReleaseMatch(candidates, track);
    } catch (error) {
      log?.call('release metadata: itunes failed: $error');
      return null;
    }
  }

  /// Searches albums and releases of [artist] in iTunes and Deezer.
  ///
  /// Network errors are swallowed and return an empty list.
  Future<List<ArtistRelease>> searchArtistReleases(
    String artist, {
    int limit = 60,
  }) async {
    final name = artist.trim();
    if (name.isEmpty) return const <ArtistRelease>[];
    // Both catalogue sources run in parallel; a hanging one no longer
    // delays the artist releases, and the outer provider timeout is 10s.
    final results = await Future.wait([
      _searchItunesAlbums(name, limit: limit),
      _searchDeezerAlbums(name, limit: limit),
    ]);
    final out = <ArtistRelease>[];
    final seen = <String>{};
    void add(ArtistRelease release) {
      final norm = normalizeForMatch(release.artist);
      final wanted = normalizeForMatch(name);
      if (norm.isEmpty || wanted.isEmpty) return;
      if (norm != wanted && !norm.contains(wanted) && !wanted.contains(norm)) {
        return;
      }
      final key = normalizeReleaseTitle(release.title);
      if (key.isEmpty || !seen.add(key)) return;
      out.add(release);
    }

    for (final release in results.expand((List<ArtistRelease> list) => list)) {
      add(release);
    }
    out.sort((a, b) {
      final da = a.releaseDate;
      final db = b.releaseDate;
      if (da == null && db == null) {
        return normalizeReleaseTitle(a.title)
            .compareTo(normalizeReleaseTitle(b.title));
      }
      if (da == null) return 1;
      if (db == null) return -1;
      final byDate = db.compareTo(da);
      if (byDate != 0) return byDate;
      return normalizeReleaseTitle(a.title)
          .compareTo(normalizeReleaseTitle(b.title));
    });
    return out.take(limit).toList(growable: false);
  }

  /// Loads the official track list of one release by its catalogue [id].
  ///
  /// [source] is `itunes` or `deezer`. Network errors are swallowed and
  /// return an empty list.
  Future<List<ReleaseTrack>> fetchReleaseTracks({
    required String source,
    required String id,
    String? artworkUrl,
  }) async {
    final cleanId = id.trim();
    if (cleanId.isEmpty) return const <ReleaseTrack>[];
    final kind = source.trim().toLowerCase();
    if (kind == 'itunes') {
      return _fetchItunesTracks(cleanId, artworkUrl: artworkUrl);
    }
    if (kind == 'deezer') {
      return _fetchDeezerTracks(cleanId, artworkUrl: artworkUrl);
    }
    return const <ReleaseTrack>[];
  }

  Future<List<ReleaseTrack>> _fetchItunesTracks(
    String collectionId, {
    String? artworkUrl,
  }) async {
    try {
      final response = await dio
          .get<dynamic>(
            'https://itunes.apple.com/lookup',
            queryParameters: {
              'id': collectionId,
              'entity': 'song',
              'limit': '200',
            },
            options: Options(
              responseType: ResponseType.json,
              receiveTimeout: timeout,
              sendTimeout: timeout,
            ),
          )
          .timeout(timeout);
      final data = response.data;
      final results = data is Map ? data['results'] : null;
      if (results is! List) return const <ReleaseTrack>[];
      String? albumCover;
      for (final raw in results) {
        if (raw is! Map) continue;
        final map = raw.cast<String, dynamic>();
        final art = map['artworkUrl100']?.toString();
        if (art != null && art.isNotEmpty) {
          albumCover = art;
          break;
        }
      }
      final fallbackCover =
          (albumCover ??
                  (artworkUrl != null && artworkUrl.isNotEmpty
                      ? artworkUrl
                      : null))
              ?.replaceAll('100x100bb', '600x600bb');
      final out = <ReleaseTrack>[];
      for (final raw in results) {
        if (raw is! Map) continue;
        final map = raw.cast<String, dynamic>();
        final wrapper = map['wrapperType']?.toString() ?? '';
        if (wrapper.isNotEmpty && wrapper != 'track') continue;
        final title = map['trackName']?.toString() ?? '';
        if (title.isEmpty) continue;
        final artist = map['artistName']?.toString() ?? '';
        final millis = map['trackTimeMillis'];
        final cover = map['artworkUrl100']?.toString();
        final number = map['trackNumber'];
        out.add(
          ReleaseTrack(
            source: 'itunes',
            id: map['trackId']?.toString() ?? '',
            title: title,
            artist: artist,
            album: map['collectionName']?.toString(),
            duration: millis is num
                ? Duration(milliseconds: millis.toInt())
                : null,
            artworkUrl:
                cover?.replaceAll('100x100bb', '600x600bb') ?? fallbackCover,
            trackNumber: number is num
                ? number.toInt()
                : int.tryParse(number?.toString() ?? ''),
          ),
        );
      }
      _sortReleaseTracks(out);
      return out;
    } catch (error) {
      log?.call('release metadata: itunes tracks failed: $error');
      return const <ReleaseTrack>[];
    }
  }

  Future<List<ReleaseTrack>> _fetchDeezerTracks(
    String albumId, {
    String? artworkUrl,
  }) async {
    try {
      final response = await dio
          .get<dynamic>(
            'https://api.deezer.com/album/$albumId',
            options: Options(
              responseType: ResponseType.json,
              receiveTimeout: timeout,
              sendTimeout: timeout,
            ),
          )
          .timeout(timeout);
      final data = response.data;
      if (data is! Map) return const <ReleaseTrack>[];
      final albumMap = data.cast<String, dynamic>();
      final albumTitle = albumMap['title']?.toString();
      final albumArtist = albumMap['artist'];
      final albumArtistName = albumArtist is Map
          ? (albumArtist['name']?.toString() ?? '')
          : '';
      final albumCover = albumMap['cover_xl']?.toString() ?? artworkUrl;
      final tracksMap = albumMap['tracks'];
      final list = tracksMap is Map ? tracksMap['data'] : null;
      if (list is! List) return const <ReleaseTrack>[];
      final out = <ReleaseTrack>[];
      for (final raw in list) {
        if (raw is! Map) continue;
        final map = raw.cast<String, dynamic>();
        final title = map['title']?.toString() ?? '';
        if (title.isEmpty) continue;
        final artistMap = map['artist'];
        final artist = artistMap is Map
            ? (artistMap['name']?.toString() ?? albumArtistName)
            : albumArtistName;
        final seconds = map['duration'];
        final position = map['track_position'];
        final trackCover = map['album'] is Map
            ? (map['album'] as Map)['cover_xl']?.toString()
            : null;
        out.add(
          ReleaseTrack(
            source: 'deezer',
            id: map['id']?.toString() ?? '',
            title: title,
            artist: artist,
            album: map['album'] is Map
                ? ((map['album'] as Map)['title']?.toString() ?? albumTitle)
                : albumTitle,
            duration: seconds is num
                ? Duration(seconds: seconds.toInt())
                : null,
            artworkUrl: (trackCover != null && trackCover.isNotEmpty)
                ? trackCover
                : albumCover,
            trackNumber: position is num
                ? position.toInt()
                : int.tryParse(position?.toString() ?? ''),
          ),
        );
      }
      _sortReleaseTracks(out);
      return out;
    } catch (error) {
      log?.call('release metadata: deezer tracks failed: $error');
      return const <ReleaseTrack>[];
    }
  }

  void _sortReleaseTracks(List<ReleaseTrack> tracks) {
    final indexed = <(int, ReleaseTrack)>[];
    for (var i = 0; i < tracks.length; i++) {
      indexed.add((i, tracks[i]));
    }
    indexed.sort((a, b) {
      final na = a.$2.trackNumber;
      final nb = b.$2.trackNumber;
      if (na != null && nb != null && na != nb) return na.compareTo(nb);
      if (na != null && nb == null) return -1;
      if (na == null && nb != null) return 1;
      return a.$1.compareTo(b.$1);
    });
    tracks
      ..clear()
      ..addAll(indexed.map((entry) => entry.$2));
  }

  Future<List<ArtistRelease>> _searchItunesAlbums(
    String name, {
    int limit = 60,
  }) async {
    final out = <ArtistRelease>[];
    try {
      final response = await dio
          .get<dynamic>(
            'https://itunes.apple.com/search',
            queryParameters: {
              'term': name,
              'entity': 'album',
              'attribute': 'artistTerm',
              'limit': '$limit',
            },
            options: Options(
              responseType: ResponseType.json,
              receiveTimeout: timeout,
              sendTimeout: timeout,
            ),
          )
          .timeout(timeout);
      final data = response.data;
      final results = data is Map ? data['results'] : null;
      if (results is List) {
        for (final raw in results) {
          if (raw is! Map) continue;
          final map = raw.cast<String, dynamic>();
          final title = map['collectionName']?.toString() ?? '';
          final artistName = map['artistName']?.toString() ?? '';
          if (title.isEmpty || artistName.isEmpty) continue;
          final artwork = map['artworkUrl100']?.toString();
          final released = map['releaseDate']?.toString();
          final trackCount = map['trackCount'];
          out.add(
            ArtistRelease(
              title: title,
              artist: artistName,
              source: 'itunes',
              kind: classifyReleaseKind(
                type: map['collectionType']?.toString(),
                trackCount: trackCount is num ? trackCount.toInt() : null,
                title: title,
              ),
              artworkUrl: artwork?.replaceAll('100x100bb', '600x600bb'),
              releaseDate: released == null
                  ? null
                  : DateTime.tryParse(released),
              id: map['collectionId']?.toString(),
            ),
          );
        }
      }
    } catch (error) {
      log?.call('release metadata: itunes albums failed: $error');
    }
    return out;
  }

  Future<List<ArtistRelease>> _searchDeezerAlbums(
    String name, {
    int limit = 60,
  }) async {
    final out = <ArtistRelease>[];
    try {
      final response = await dio
          .get<dynamic>(
            'https://api.deezer.com/search/album',
            queryParameters: {'q': name, 'limit': '$limit'},
            options: Options(
              responseType: ResponseType.json,
              receiveTimeout: timeout,
              sendTimeout: timeout,
            ),
          )
          .timeout(timeout);
      final data = response.data;
      final results = data is Map ? data['data'] : null;
      if (results is List) {
        for (final raw in results) {
          if (raw is! Map) continue;
          final map = raw.cast<String, dynamic>();
          final title = map['title']?.toString() ?? '';
          final artistMap = map['artist'];
          final artistName = artistMap is Map
              ? (artistMap['name']?.toString() ?? '')
              : '';
          if (title.isEmpty || artistName.isEmpty) continue;
          final trackCount = map['nb_tracks'];
          out.add(
            ArtistRelease(
              title: title,
              artist: artistName,
              source: 'deezer',
              kind: classifyReleaseKind(
                type: map['record_type']?.toString(),
                trackCount: trackCount is num ? trackCount.toInt() : null,
                title: title,
              ),
              artworkUrl: map['cover_xl']?.toString(),
              id: map['id']?.toString(),
            ),
          );
        }
      }
    } catch (error) {
      log?.call('release metadata: deezer albums failed: $error');
    }
    return out;
  }

  Future<ReleaseMatch?> _lookupDeezer(String term, SourceTrack track) async {
    try {
      final response = await dio
          .get<dynamic>(
            'https://api.deezer.com/search',
            queryParameters: {'q': term, 'limit': '5'},
            options: Options(
              responseType: ResponseType.json,
              receiveTimeout: timeout,
              sendTimeout: timeout,
            ),
          )
          .timeout(timeout);
      final data = response.data;
      if (data is! Map) return null;
      final rawResults = data['data'];
      if (rawResults is! List) return null;
      final candidates = <ReleaseMatch>[];
      for (final raw in rawResults) {
        if (raw is! Map) continue;
        final map = raw.cast<String, dynamic>();
        final title = map['title']?.toString() ?? '';
        final artist = map['artist'];
        final artistName = artist is Map
            ? (artist['name']?.toString() ?? '')
            : '';
        if (title.isEmpty || artistName.isEmpty) continue;
        final album = map['album'];
        final albumName = album is Map
            ? (album['title']?.toString() ?? '')
            : null;
        final cover = album is Map ? album['cover_xl']?.toString() : null;
        final seconds = map['duration'];
        candidates.add(
          ReleaseMatch(
            source: 'deezer',
            title: title,
            artist: artistName,
            album: albumName,
            duration: seconds is num
                ? Duration(seconds: seconds.toInt())
                : null,
            artworkUrl: cover,
            trackId: map['id']?.toString(),
            isrc: map['isrc']?.toString(),
          ),
        );
      }
      return pickReleaseMatch(candidates, track);
    } catch (error) {
      log?.call('release metadata: deezer failed: $error');
      return null;
    }
  }
}

/// Picks the catalogue entry that best matches [track].
ReleaseMatch? pickReleaseMatch(
  List<ReleaseMatch> candidates,
  SourceTrack track,
) {
  ReleaseMatch? best;
  var bestScore = 0.0;
  final trackDuration = track.duration;
  for (final candidate in candidates) {
    if (!candidate.matchesTrack(track)) continue;
    var score = 0.0;
    if (normalizeForMatch(candidate.title) == normalizeForMatch(track.title)) {
      score += 4;
    } else {
      score +=
          2 *
          jaccardSimilarity(
            normalizeForMatch(candidate.title),
            normalizeForMatch(track.title),
          );
    }
    if (normalizeForMatch(candidate.artist) ==
        normalizeForMatch(track.artist)) {
      score += 4;
    } else {
      score +=
          2 *
          jaccardSimilarity(
            normalizeForMatch(candidate.artist),
            normalizeForMatch(track.artist),
          );
    }
    final officialDuration = candidate.duration;
    if (trackDuration != null && officialDuration != null) {
      final diff = (trackDuration.inSeconds - officialDuration.inSeconds).abs();
      if (diff <= 2) {
        score += 3;
      } else if (diff <= 5) {
        score += 1;
      } else if (diff > 7) {
        score -= 2;
      }
    }
    if (score > bestScore) {
      bestScore = score;
      best = candidate;
    }
  }
  return best;
}

final class _CachedRelease {
  const _CachedRelease({required this.match, required this.at});

  final ReleaseMatch? match;
  final DateTime at;
}

/// `true` when [url] points to a high-resolution cover (600x600, 500x500,
/// 1000x1000, YouTube maxres/sd or SoundCloud t500x500).
bool isHdArtworkUrl(String? url) {
  if (url == null || url.isEmpty) return false;
  final lower = url.toLowerCase();
  return lower.contains('600x600') ||
      lower.contains('500x500') ||
      lower.contains('1000x1000') ||
      lower.contains('w544') ||
      lower.contains('maxresdefault') ||
      lower.contains('sddefault') ||
      lower.contains('t500x500') ||
      lower.contains('cover_xl');
}

/// `true` when [url] is a known low-resolution preview or is missing.
bool isLowResArtworkUrl(String? url) {
  if (url == null || url.isEmpty) return true;
  if (isHdArtworkUrl(url)) return false;
  final lower = url.toLowerCase();
  return lower.contains('100x100') ||
      lower.contains('200x200') ||
      lower.contains('w60') ||
      lower.contains('hqdefault') ||
      lower.contains('mqdefault') ||
      lower.contains('/default.') ||
      lower.contains('-large.') ||
      lower.contains('-t200x200') ||
      lower.contains('cover_small') ||
      lower.contains('cover_medium') ||
      lower.contains('150x150');
}
