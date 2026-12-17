import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:spacesound/core/providers/network_providers.dart';
import 'package:spacesound/features/sources/music_source.dart';
import 'package:spacesound/features/my_space/domain/match_score.dart';
import 'package:spacesound/features/my_space/domain/release_metadata.dart';
import 'package:spacesound/features/my_space/domain/track_fingerprint.dart';
import 'package:spacesound/features/sources/models/source_track.dart';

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

/// Most played tracks first; unknown play counts keep their search order.
void _sortByPopularity(List<SourceTrack> tracks) {
  final indexed = tracks.asMap().entries.toList(growable: false);
  indexed.sort((a, b) {
    final playsA = a.value.playCount;
    final playsB = b.value.playCount;
    final pa = playsA ?? -1;
    final pb = playsB ?? -1;
    if (pa != pb) return pb.compareTo(pa);
    final officialA = isOfficialRelease(a.value) ? 1 : 0;
    final officialB = isOfficialRelease(b.value) ? 1 : 0;
    if (officialA != officialB) return officialB.compareTo(officialA);
    return a.key.compareTo(b.key);
  });
  tracks
    ..clear()
    ..addAll(indexed.map((entry) => entry.value));
}

List<SourceTrack> _filterArtistTracks(
  Iterable<SourceTrack> input,
  String artist, {
  int limit = 25,
}) {
  final out = <SourceTrack>[];
  final seen = <String>{};
  for (final track in input) {
    if (track.isPreview) continue;
    if (!_sameArtist(track.artist, artist)) continue;
    final key = '${normalizeText(track.title)}|${normalizeText(track.artist)}';
    if (!seen.add(key)) continue;
    out.add(track);
  }
  _sortByPopularity(out);
  return out.length > limit ? out.take(limit).toList(growable: false) : out;
}

/// Whether the track album is the wanted album or contains it.
bool _trackBelongsToAlbum(SourceTrack track, String album) {
  final trackAlbum = track.album;
  if (trackAlbum == null || trackAlbum.isEmpty) return false;
  final wanted = album.trim().toLowerCase();
  final actual = trackAlbum.trim().toLowerCase();
  return actual == wanted || actual.contains(wanted) || wanted.contains(actual);
}

/// Artist tracks, preferring those whose album matches [album].
/// When no track carries the album name, all artist tracks are used.
List<SourceTrack> _filterArtistTracksByAlbum(
  Iterable<SourceTrack> input,
  String artist,
  String album, {
  int limit = 25,
}) {
  final withAlbum = <SourceTrack>[];
  final withoutAlbum = <SourceTrack>[];
  for (final track in input) {
    if (track.isPreview) continue;
    if (!_sameArtist(track.artist, artist)) continue;
    if (album.isEmpty || _trackBelongsToAlbum(track, album)) {
      withAlbum.add(track);
    } else {
      withoutAlbum.add(track);
    }
  }
  // Prefer tracks that carry the album name; fall back to all artist tracks.
  final chosen = withAlbum.isNotEmpty ? withAlbum : withoutAlbum;
  return _filterArtistTracks(chosen, artist, limit: limit);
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

/// Streams the artist header and popular tracks as soon as each source
/// answers. The header is emitted at once, so the page opens instantly and
/// the tracks fill in progressively without waiting for slow sources.
final artistProfileProvider = StreamProvider.family<ArtistProfile, String>((
  ref,
  artist,
) async* {
  final name = artist.trim();
  if (name.isEmpty) {
    yield const ArtistProfile(name: '');
    return;
  }
  // Immediate header: the page draws before any network work finishes.
  yield ArtistProfile(name: name, tracksLoading: true);
  final pending = <Future<_SourceResult>>[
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
  ];
  var combined = <SourceTrack>[];
  var anyOk = false;
  var lastKey = '';
  while (pending.isNotEmpty) {
    final pair = await Future.any(
      pending.map((future) async => (future, await future)),
    );
    pending.remove(pair.$1);
    final result = pair.$2;
    anyOk = anyOk || result.ok;
    combined = <SourceTrack>[...combined, ...result.tracks];
    final found = _filterArtistTracks(combined, name, limit: 20);
    final key = found.map((t) => '${t.source}:${t.id}').join(',');
    if (found.isNotEmpty && key != lastKey) {
      lastKey = key;
      yield ArtistProfile(
        name: name,
        tracks: found,
        avatarUrl: _avatarFromTracks(found),
        tracksLoading: pending.isNotEmpty,
      );
    }
  }
  final finalTracks = _filterArtistTracks(combined, name, limit: 20);
  yield ArtistProfile(
    name: name,
    tracks: finalTracks,
    avatarUrl: _avatarFromTracks(finalTracks),
    tracksFailed: !anyOk && finalTracks.isEmpty,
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

/// Tracks of one album: searches the existing sources by artist and album.
final artistAlbumTracksProvider =
    FutureProvider.family<List<SourceTrack>, ({String artist, String album})>((
      ref,
      query,
    ) async {
      final search = '${query.artist} ${query.album}'.trim();
      if (search.isEmpty) return const <SourceTrack>[];
      final raw = await _searchSources(ref, search, limit: 50);
      // Search results often do not carry the album field, so prefer
      // tracks whose album matches the album name; fall back to all
      // artist tracks when none carry the album.
      var matched = _filterArtistTracksByAlbum(
        raw.tracks,
        query.artist,
        query.album,
        limit: 25,
      );
      if (matched.isEmpty && query.album.isNotEmpty) {
        final albumOnly = await _searchSources(ref, query.album, limit: 50);
        matched = _filterArtistTracksByAlbum(
          albumOnly.tracks,
          query.artist,
          query.album,
          limit: 25,
        );
      }
      return matched;
    });
