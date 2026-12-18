import 'dart:math' as math;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:spacesound/core/providers/network_providers.dart';
import 'package:spacesound/features/my_space/domain/release_metadata.dart';
import 'package:spacesound/features/my_space/domain/track_fingerprint.dart';
import 'package:spacesound/features/sources/models/source_track.dart';
import 'package:spacesound/features/sources/music_source.dart';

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
    artistsMatch(candidate, wanted);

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
      if (client == null) return const <ArtistRelease>[];
      try {
        return await client
            .searchArtistReleases(name, limit: 60)
            .timeout(_releasesTimeout);
      } catch (_) {
        return const <ArtistRelease>[];
      }
    });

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
      if (official.isNotEmpty) return official;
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
