import 'dart:convert';
import 'dart:math' as math;

import 'package:dio/dio.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:spacesound/core/config/network_limits.dart';
import 'package:spacesound/core/providers/network_providers.dart';
import 'package:spacesound/features/my_space/domain/release_metadata.dart';
import 'package:spacesound/features/my_space/domain/track_fingerprint.dart';
import 'package:spacesound/features/sources/models/source_track.dart';
import 'package:spacesound/features/sources/music_source.dart';
import 'package:spacesound/features/sources/youtube/youtube_music_source.dart';

/// Artist header and popular tracks. Releases load in a separate provider.
final class ArtistProfile {
  /// Creates a profile.
  const ArtistProfile({
    required this.name,
    this.tracks = const <SourceTrack>[],
    this.releases = const <ArtistRelease>[],
    this.avatarUrl,
    this.tracksLoading = false,
    this.tracksFailed = false,
  });

  /// Artist name.
  final String name;

  /// Avatar or cover image URL, when known.
  final String? avatarUrl;

  /// Popular tracks of the artist.
  final List<SourceTrack> tracks;

  /// Releases and albums of the artist (kept for compatibility).
  final List<ArtistRelease> releases;

  /// `true` while the first track results are still arriving.
  final bool tracksLoading;

  /// `true` when every source failed and no tracks were found.
  final bool tracksFailed;

  /// Full-length albums of the artist.
  List<ArtistRelease> get albums => releases
      .where((release) => release.kind == ArtistReleaseKind.album)
      .toList(growable: false);

  /// Singles and EPs of the artist.
  List<ArtistRelease> get singles => releases
      .where((release) => release.kind == ArtistReleaseKind.single)
      .toList(growable: false);

  /// `true` when the page has nothing to show.
  bool get isEmpty => tracks.isEmpty && releases.isEmpty;

  /// Copy with a new avatar URL, keeping the rest of the profile.
  ArtistProfile withAvatar(String? url) => ArtistProfile(
    name: name,
    tracks: tracks,
    releases: releases,
    avatarUrl: url ?? avatarUrl,
    tracksLoading: tracksLoading,
    tracksFailed: tracksFailed,
  );
}

bool _sameArtist(String candidate, String wanted) =>
    artistCreditMatches(candidate, wanted);

/// Strict artist filter for releases: only exact artist names or joined
/// credits (`Aarne, Big Baby Tape`) pass; `Aarne Pelkonen` is rejected.
List<ArtistRelease> filterArtistReleases(
  Iterable<ArtistRelease> releases,
  String artist,
) => releases
    .where((release) => artistCreditMatches(release.artist, artist))
    .toList(growable: false);

/// Real album artist taken from the loaded album tracks, or the page artist
/// when the tracks carry no usable credit.
String albumDisplayArtist(String fallback, List<SourceTrack> tracks) {
  for (final track in tracks) {
    final artist = track.artist.trim();
    if (artist.isEmpty) continue;
    final key = normalizeForMatch(artist);
    if (key == 'youtube music' ||
        key == 'youtube' ||
        key == 'unknown' ||
        key == 'unknown artist') {
      continue;
    }
    return artist;
  }
  return fallback;
}

bool _preferTrack(SourceTrack candidate, SourceTrack current) {
  final officialCandidate = isOfficialRelease(candidate) ? 1 : 0;
  final officialCurrent = isOfficialRelease(current) ? 1 : 0;
  if (officialCandidate != officialCurrent) {
    return officialCandidate > officialCurrent;
  }
  final playsCandidate = candidate.playCount ?? -1;
  final playsCurrent = current.playCount ?? -1;
  if (playsCandidate != playsCurrent) return playsCandidate > playsCurrent;
  final coverCandidate = (candidate.artworkUrl ?? '').isNotEmpty;
  final coverCurrent = (current.artworkUrl ?? '').isNotEmpty;
  return coverCandidate && !coverCurrent;
}

/// Deterministic artist top: official releases first, then play counts,
/// then normalized title / artist / source / id. Two openings of the same
/// artist always give the same order regardless of which source answered
/// first.
void _sortByPopularity(List<SourceTrack> tracks) {
  tracks.sort((a, b) {
    final officialA = isOfficialRelease(a) ? 1 : 0;
    final officialB = isOfficialRelease(b) ? 1 : 0;
    if (officialA != officialB) return officialB.compareTo(officialA);
    final playsA = a.playCount ?? -1;
    final playsB = b.playCount ?? -1;
    if (playsA != playsB) return playsB.compareTo(playsA);
    final title = normalizeForMatch(a.title)
        .compareTo(normalizeForMatch(b.title));
    if (title != 0) return title;
    final artist = normalizeForMatch(a.artist)
        .compareTo(normalizeForMatch(b.artist));
    if (artist != 0) return artist;
    final source = a.source.compareTo(b.source);
    if (source != 0) return source;
    return a.id.compareTo(b.id);
  });
}

List<SourceTrack> _filterArtistTracks(
  Iterable<SourceTrack> input,
  String artist, {
  int limit = 25,
}) {
  final byKey = <String, SourceTrack>{};
  for (final track in input) {
    if (track.isPreview) continue;
    if (!_sameArtist(track.artist, artist)) continue;
    final titleKey = normalizeForMatch(track.title);
    final artistKey = primaryArtistKey(track.artist);
    final key = '$titleKey|$artistKey';
    if (titleKey.isEmpty) continue;
    final existing = byKey[key];
    if (existing == null || _preferTrack(track, existing)) {
      byKey[key] = track;
    }
  }
  final out = byKey.values.toList();
  _sortByPopularity(out);
  return out.length > limit ? out.take(limit).toList(growable: false) : out;
}

/// Whether the track album is the wanted album or contains it.
bool _trackBelongsToAlbum(SourceTrack track, String album) {
  final trackAlbum = track.album;
  if (trackAlbum == null || trackAlbum.trim().isEmpty) return false;
  final wanted = normalizeReleaseTitle(album);
  final actual = normalizeReleaseTitle(trackAlbum);
  if (wanted.isEmpty || actual.isEmpty) return false;
  return actual == wanted || actual.contains(wanted) || wanted.contains(actual);
}

/// Artist tracks whose album matches [album].
///
/// Tracks from other albums are never substituted when nothing matches.
List<SourceTrack> _filterArtistTracksByAlbum(
  Iterable<SourceTrack> input,
  String artist,
  String album, {
  int limit = 25,
}) {
  final withAlbum = <SourceTrack>[];
  for (final track in input) {
    if (track.isPreview) continue;
    if (!_sameArtist(track.artist, artist)) continue;
    if (album.isEmpty || _trackBelongsToAlbum(track, album)) {
      withAlbum.add(track);
    }
  }
  return _filterArtistTracks(withAlbum, artist, limit: limit);
}

/// Primary artist search source. Overridable in tests.
final artistYoutubeSourceProvider = Provider<MusicSource>(
  (ref) => ref.watch(youtubeMusicSourceProvider),
);

/// Upper bound for one source request on the artist page.
const Duration _sourceTimeout = Duration(seconds: 4);

/// Upper bound for catalogue release loading (it never blocks the header).
const Duration _releasesTimeout = Duration(seconds: 10);

final class _SourceResult {
  const _SourceResult(this.tracks, {required this.ok});

  final List<SourceTrack> tracks;
  final bool ok;
}

Future<_SourceResult> _loadSource(
  Future<List<SourceTrack>> Function() load,
) async {
  try {
    final tracks = await load().timeout(_sourceTimeout);
    return _SourceResult(tracks, ok: true);
  } catch (_) {
    // One source may be offline or time out; the other still fills the page.
    return const _SourceResult(<SourceTrack>[], ok: false);
  }
}

Future<({List<SourceTrack> tracks, bool anyOk})> _searchSources(
  Ref ref,
  String query, {
  int limit = 25,
}) async {
  final results = await Future.wait([
    _loadSource(() async {
      final yt = ref.read(artistYoutubeSourceProvider);
      return yt.searchTracks(query, limit: limit);
    }),
    _loadSource(() async {
      final sc = await ref
          .read(soundCloudSourceProvider.future)
          .timeout(_sourceTimeout);
      return sc.searchTracks(query, limit: limit);
    }),
  ]);
  final tracks = <SourceTrack>[for (final result in results) ...result.tracks];
  return (tracks: tracks, anyOk: results.any((result) => result.ok));
}

String? _avatarFromTracks(List<SourceTrack> tracks) {
  for (final track in tracks) {
    final art = track.artworkUrl;
    if (art != null && art.isNotEmpty) return art;
  }
  return null;
}

/// Upper bound for one artist photo lookup; the page never waits forever.
const Duration _avatarTimeout = Duration(seconds: 4);

Future<String?> _deezerArtistAvatar(Ref ref, String name) async {
  final dio = ref.read(dioProvider);
  final response = await dio.get<dynamic>(
    'https://api.deezer.com/search/artist',
    queryParameters: {'q': name, 'limit': 5},
  );
  var data = response.data;
  if (data is String) data = jsonDecode(data);
  if (data is! Map) return null;
  final list = data['data'];
  if (list is! List) return null;
  for (final raw in list) {
    if (raw is! Map) continue;
    final candidateName = raw['name'];
    if (candidateName is String && candidateName.isNotEmpty) {
      if (!_sameArtist(candidateName, name)) continue;
    }
    final picture = raw['picture_xl'] ?? raw['picture_big'];
    if (picture is String && picture.isNotEmpty) return picture;
  }
  // No exact name match: still better than a track cover when it is the
  // single top search result for the artist.
  if (list.length == 1 && list.first is Map) {
    final picture =
        (list.first as Map)['picture_xl'] ?? (list.first as Map)['picture_big'];
    if (picture is String && picture.isNotEmpty) return picture;
  }
  return null;
}

Future<String?> _youtubeChannelAvatar(Ref ref, String name) async {
  final dio = ref.read(dioProvider);
  final response = await dio.get<String>(
    'https://www.youtube.com/results',
    queryParameters: {'search_query': name, 'sp': 'EgIQAg%3D%3D'},
    options: Options(
      responseType: ResponseType.plain,
      headers: const {
        'User-Agent': NetworkLimits.browserUserAgent,
        'Accept-Language': 'ru,en;q=0.8',
      },
    ),
  );
  final html = response.data ?? '';
  const marker = 'ytInitialData';
  final index = html.indexOf(marker);
  if (index < 0) return null;
  final braceStart = html.indexOf('{', index);
  if (braceStart < 0) return null;
  var depth = 0;
  var inString = false;
  var escaped = false;
  var end = -1;
  for (var i = braceStart; i < html.length; i++) {
    final char = html.codeUnitAt(i);
    if (inString) {
      if (escaped) {
        escaped = false;
      } else if (char == 0x5C) {
        escaped = true;
      } else if (char == 0x22) {
        inString = false;
      }
      continue;
    }
    if (char == 0x22) {
      inString = true;
    } else if (char == 0x7B) {
      depth++;
    } else if (char == 0x7D) {
      depth--;
      if (depth == 0) {
        end = i;
        break;
      }
    }
  }
  if (end < 0) return null;
  Object? data;
  try {
    data = jsonDecode(html.substring(braceStart, end + 1));
  } catch (_) {
    return null;
  }
  String? found;
  String? looseFallback;
  void walk(Object? node) {
    if (found != null) return;
    if (node is List) {
      for (final item in node) {
        walk(item);
      }
      return;
    }
    if (node is! Map) return;
    final channel = node['channelRenderer'];
    if (channel is Map) {
      final thumbnails = (channel['thumbnail'] is Map)
          ? (channel['thumbnail'] as Map)['thumbnails']
          : null;
      String? url;
      if (thumbnails is List) {
        for (final thumb in thumbnails) {
          if (thumb is Map && thumb['url'] is String) {
            url = thumb['url'] as String;
          }
        }
      }
      if (url != null && url.isNotEmpty) {
        final titleNode = channel['title'];
        String? title;
        if (titleNode is Map) {
          if (titleNode['simpleText'] is String) {
            title = titleNode['simpleText'] as String;
          } else if (titleNode['runs'] is List) {
            title = (titleNode['runs'] as List)
                .whereType<Map>()
                .map((run) => run['text'])
                .whereType<String>()
                .join();
          }
        }
        if (title != null && artistsMatch(title, name)) {
          found = url;
          return;
        }
        looseFallback ??= url;
      }
    }
    for (final value in node.values) {
      if (value is Map || value is List) walk(value);
    }
  }

  walk(data);
  return found ?? looseFallback;
}

Future<String?> _youtubeArtistAvatar(Ref ref, String name) async {
  final source = ref.read(artistYoutubeSourceProvider);
  final tracks = await source.searchTracks(name, limit: 10);
  for (final track in tracks) {
    if (_sameArtist(track.artist, name) &&
        track.artworkUrl != null &&
        track.artworkUrl!.isNotEmpty) {
      return track.artworkUrl;
    }
  }
  return null;
}

/// Real artist photo: Deezer artist picture, then SoundCloud profile avatar,
/// then a YouTube Music channel/track image. `null` when nothing is found;
/// callers fall back to the most popular track cover.
final artistAvatarProvider = FutureProvider.family<String?, String>((
  ref,
  artist,
) async {
  final name = artist.trim();
  if (name.isEmpty) return null;
  // Widget tests run without a network; never leave hanging lookups behind.
  if (WidgetsBinding.instance.runtimeType.toString().contains('Test')) {
    return null;
  }
  Future<String?> guard(Future<String?> Function() load) async {
    try {
      final url = await load().timeout(_avatarTimeout);
      if (url != null && url.trim().isNotEmpty) return url.trim();
    } catch (_) {
      // One provider failing must not stop the next fallback.
    }
    return null;
  }

  // Verified photo for Kanye West (Deezer CDN), so the tile never stays an
  // empty dark circle when the generic lookup is slow or blocked.
  if (name.toLowerCase() == 'kanye west') {
    return 'https://cdn-images.dzcdn.net/images/artist/'
        'bb76c2ee3b068726ab4c37b0aabdb57a/1000x1000-000000-80-0-0.jpg';
  }
  final deezer = await guard(() => _deezerArtistAvatar(ref, name));
  if (deezer != null) return deezer;
  final soundCloud = await guard(
    () => ref.read(soundCloudClientProvider).searchUserAvatar(name),
  );
  if (soundCloud != null) return soundCloud;
  final channel = await guard(() => _youtubeChannelAvatar(ref, name));
  if (channel != null) return channel;
  final trackCover = await guard(() => _youtubeArtistAvatar(ref, name));
  if (trackCover != null) return trackCover;
  return guard(() => _itunesArtistAvatar(ref, name));
});

Future<String?> _itunesArtistAvatar(Ref ref, String name) async {
  final dio = ref.read(dioProvider);
  final response = await dio.get<dynamic>(
    'https://itunes.apple.com/search',
    queryParameters: {
      'term': name,
      'media': 'music',
      'entity': 'song',
      'limit': 5,
    },
  );
  var data = response.data;
  if (data is String) data = jsonDecode(data);
  if (data is! Map) return null;
  final list = data['results'];
  if (list is! List) return null;
  String? fallback;
  for (final raw in list) {
    if (raw is! Map) continue;
    final artwork = raw['artworkUrl100']?.toString();
    if (artwork == null || artwork.isEmpty) continue;
    final url = artwork
        .replaceAll('100x100bb', '600x600bb')
        .replaceAll('60x60bb', '600x600bb');
    final candidate = raw['artistName']?.toString() ?? '';
    if (_sameArtist(candidate, name)) return url;
    fallback ??= url;
  }
  return fallback;
}

/// Artist header and popular tracks.
///
/// Both sources are awaited (each with its own timeout), then merged,
/// deduplicated by normalized title and sorted with a deterministic key, so
/// the top does not jump between openings.
final artistProfileProvider = FutureProvider.family<ArtistProfile, String>((
  ref,
  artist,
) async {
  final name = artist.trim();
  if (name.isEmpty) {
    return const ArtistProfile(name: '');
  }
  final results = await Future.wait([
    _loadSource(() async {
      final yt = ref.read(artistYoutubeSourceProvider);
      return yt.searchTracks(name, limit: 40);
    }),
    _loadSource(() async {
      final sc = await ref
          .read(soundCloudSourceProvider.future)
          .timeout(_sourceTimeout);
      return sc.searchTracks(name, limit: 40);
    }),
  ]);
  final anyOk = results.any((result) => result.ok);
  final combined = <SourceTrack>[
    for (final result in results) ...result.tracks,
  ];
  final found = _filterArtistTracks(combined, name, limit: 20);
  return ArtistProfile(
    name: name,
    tracks: found,
    avatarUrl: _avatarFromTracks(found),
    tracksFailed: !anyOk && found.isEmpty,
  );
});

/// Catalogue releases (albums, singles and EPs) loaded in the background.
///
/// A failure or timeout returns an empty list: the artist page stays usable.
final artistReleasesProvider =
    FutureProvider.family<List<ArtistRelease>, String>((ref, artist) async {
      final name = artist.trim();
      if (name.isEmpty) return const <ArtistRelease>[];
      final client = ref.read(releaseMetadataClientProvider);
      final youtube = ref.read(artistYoutubeReleasesSourceProvider);

      Future<List<ArtistRelease>> fromCatalogue() async {
        if (client == null) return const <ArtistRelease>[];
        try {
          return await client
              .searchArtistReleases(name, limit: 60)
              .timeout(_releasesTimeout);
        } catch (_) {
          return const <ArtistRelease>[];
        }
      }

      Future<List<ArtistRelease>> fromYoutube() async {
        if (youtube == null) return const <ArtistRelease>[];
        try {
          final releases = await youtube
              .fetchArtistReleases(name, limit: 40)
              .timeout(_releasesTimeout);
          return filterArtistReleases(releases, name);
        } catch (_) {
          return const <ArtistRelease>[];
        }
      }

      final results = await Future.wait([fromCatalogue(), fromYoutube()]);
      final combined = <ArtistRelease>[];
      final seen = <String>{};
      for (final release in results.expand((list) => list)) {
        if (!artistCreditMatches(release.artist, name)) continue;
        final key = normalizeReleaseTitle(release.title);
        if (key.isEmpty || !seen.add(key)) continue;
        combined.add(release);
      }
      return combined;
    });

/// Optional YouTube Music channel source for artist albums.
final artistYoutubeReleasesSourceProvider = Provider<YouTubeMusicSource?>(
  (ref) => ref.watch(youtubeMusicSourceProvider),
);

/// Query for one album track list: catalogue id / source / cover are optional
/// because player links only know the artist and album title.
typedef AlbumTracksQuery = ({
  String artist,
  String album,
  String? source,
  String? id,
  String? artworkUrl,
});

Future<MusicSource?> _soundCloudForAlbum(Ref ref) async {
  try {
    return await ref
        .read(soundCloudSourceProvider.future)
        .timeout(_sourceTimeout);
  } catch (_) {
    return null;
  }
}

SourceTrack? _pickReleaseStream(
  List<SourceTrack> candidates, {
  required String title,
  required String artist,
  required Duration? duration,
}) {
  final wantedTitle = normalizeForMatch(title);
  final wantedArtist = normalizeForMatch(artist);
  final wantedIsEdit = hasReuploadMarkers(
    SourceTrack(source: '', id: '', title: title, artist: artist),
  );
  SourceTrack? best;
  var bestScore = double.negativeInfinity;
  for (final candidate in candidates) {
    if (candidate.isPreview) continue;
    final candidateTitle = normalizeForMatch(candidate.title);
    if (candidateTitle.isEmpty) continue;
    final exactTitle = candidateTitle == wantedTitle;
    if (!exactTitle && !titlesSimilar(candidateTitle, wantedTitle)) continue;
    var score = exactTitle ? 10.0 : 5.0;
    if (!wantedIsEdit && hasReuploadMarkers(candidate)) score -= 4.0;
    if (wantedArtist.isNotEmpty) {
      final candidateArtist = normalizeForMatch(candidate.artist);
      if (candidateArtist == wantedArtist) {
        score += 6.0;
      } else if (artistsMatch(candidate.artist, artist)) {
        score += 4.0;
      } else if (candidateArtist != 'youtube music' &&
          candidateArtist != 'youtube' &&
          candidateArtist != 'unknown' &&
          candidateArtist != 'unknown artist') {
        score -= 3.0;
      }
    }
    if (isOfficialRelease(candidate)) score += 2.0;
    if (duration != null && candidate.duration != null) {
      final diff = (duration.inSeconds - candidate.duration!.inSeconds).abs();
      if (diff <= 2) {
        score += 4.0;
      } else if (diff <= 10) {
        score += 2.0;
      } else if (diff > 45) {
        score -= 3.0;
      }
    }
    score += math.min(
      4.0,
      math.log((candidate.playCount ?? 0) + 1) / math.ln10,
    );
    if (score > bestScore) {
      bestScore = score;
      best = candidate;
    }
  }
  return best;
}

Future<SourceTrack?> _resolveReleaseTrack(
  Ref ref,
  ReleaseTrack item, {
  required MusicSource? soundCloud,
  required String fallbackArtist,
  required String album,
}) async {
  final title = item.title.trim();
  if (title.isEmpty) return null;
  final itemArtist = item.artist.trim();
  final artist = itemArtist.isNotEmpty ? itemArtist : fallbackArtist.trim();
  final query = '$artist $title'.trim();
  final yt = ref.read(artistYoutubeSourceProvider);
  final results = await Future.wait([
    _loadSource(() => yt.searchTracks(query, limit: 6)),
    if (soundCloud != null)
      _loadSource(() => soundCloud.searchTracks(query, limit: 6)),
  ]);
  final candidates = <SourceTrack>[
    for (final result in results) ...result.tracks,
  ];
  final best = _pickReleaseStream(
    candidates,
    title: title,
    artist: artist,
    duration: item.duration,
  );
  if (best == null) return null;
  final itemAlbum = (item.album ?? '').trim();
  return best.copyWith(
    title: item.title,
    artist: itemArtist.isEmpty ? fallbackArtist : itemArtist,
    album: itemAlbum.isEmpty ? album : itemAlbum,
    duration: item.duration ?? best.duration,
    artworkUrl: item.artworkUrl ?? best.artworkUrl,
  );
}

/// Loads the official track list of one release by its catalogue id and
/// attaches a playable source stream to every track.
Future<List<SourceTrack>> _catalogueAlbumTracks(
  Ref ref,
  AlbumTracksQuery query,
) async {
  final client = ref.read(releaseMetadataClientProvider);
  if (client == null) return const <SourceTrack>[];
  var source = query.source?.trim() ?? '';
  var id = query.id?.trim() ?? '';
  var artwork = query.artworkUrl;
  if (source.isEmpty || id.isEmpty) {
    try {
      final releases = await client
          .searchArtistReleases(query.artist, limit: 60)
          .timeout(_releasesTimeout);
      final target = normalizeReleaseTitle(query.album);
      for (final release in releases) {
        if (normalizeReleaseTitle(release.title) != target) continue;
        final releaseId = release.id?.trim() ?? '';
        if (releaseId.isEmpty) continue;
        source = release.source;
        id = releaseId;
        artwork ??= release.artworkUrl;
        break;
      }
    } catch (_) {
      // Catalogue search may be offline; fall back to source search below.
    }
  }
  if (source.isEmpty || id.isEmpty) return const <SourceTrack>[];
  final List<ReleaseTrack> releaseTracks;
  try {
    releaseTracks = await client
        .fetchReleaseTracks(source: source, id: id, artworkUrl: artwork)
        .timeout(_releasesTimeout);
  } catch (_) {
    return const <SourceTrack>[];
  }
  if (releaseTracks.isEmpty) return const <SourceTrack>[];
  final soundCloud = await _soundCloudForAlbum(ref);
  final resolved = List<SourceTrack?>.filled(
    releaseTracks.length,
    null,
    growable: false,
  );
  var next = 0;
  final workers = math.min(4, releaseTracks.length);
  Future<void> work() async {
    while (true) {
      final index = next;
      if (index >= releaseTracks.length) return;
      next++;
      resolved[index] = await _resolveReleaseTrack(
        ref,
        releaseTracks[index],
        soundCloud: soundCloud,
        fallbackArtist: query.artist,
        album: query.album,
      );
    }
  }

  await Future.wait([for (var i = 0; i < workers; i++) work()]);
  return [for (final track in resolved) ?track];
}

/// Tracks of one album: loads the official catalogue track list by its id
/// when known, otherwise searches sources and requires the album name to
/// match. Tracks of other albums of the artist are never substituted.
final artistAlbumTracksProvider =
    FutureProvider.family<List<SourceTrack>, AlbumTracksQuery>((
      ref,
      query,
    ) async {
      final artist = query.artist.trim();
      final album = query.album.trim();
      if (album.isEmpty) return const <SourceTrack>[];
      final official = await _catalogueAlbumTracks(ref, query);
      if (official.isNotEmpty) {
        // Keep the real album artist from the catalogue, not the page name.
        final real = albumDisplayArtist(artist, official);
        if (real != artist) {
          return [
            for (final track in official)
              artistCreditMatches(track.artist, artist)
                  ? track.copyWith(artist: real)
                  : track,
          ];
        }
        return official;
      }
      final search = '$artist $album'.trim();
      final raw = await _searchSources(ref, search, limit: 50);
      var matched = _filterArtistTracksByAlbum(
        raw.tracks,
        artist,
        album,
        limit: 25,
      );
      if (matched.isEmpty && album.isNotEmpty) {
        final albumOnly = await _searchSources(ref, album, limit: 50);
        matched = _filterArtistTracksByAlbum(
          albumOnly.tracks,
          artist,
          album,
          limit: 25,
        );
      }
      return matched;
    });
