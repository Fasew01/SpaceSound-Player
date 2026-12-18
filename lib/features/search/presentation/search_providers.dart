import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:spacesound/core/providers/network_providers.dart';
import 'package:spacesound/features/my_space/domain/track_fingerprint.dart';
import 'package:spacesound/features/sources/models/source_track.dart';

/// Focus node of the Search field, used by the Ctrl+F shortcut.
final FocusNode searchFocusNode = FocusNode(debugLabel: 'search');

/// Query typed by the user, already debounced (spec 8.6: 350 ms).
final class SearchQueryNotifier extends Notifier<String> {
  Timer? _debounce;

  @override
  String build() {
    ref.onDispose(() => _debounce?.cancel());
    return '';
  }

  /// Stores the query after the debounce delay.
  void setQuery(String query) {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 350), () {
      state = query;
    });
  }
}

/// Current search query.
final searchQueryProvider = NotifierProvider<SearchQueryNotifier, String>(
  SearchQueryNotifier.new,
);

/// Compact artist hit shown above the track list when the query names an
/// artist.
final class SearchArtistHit {
  /// Creates an artist hit.
  const SearchArtistHit({
    required this.name,
    this.artworkUrl,
    this.officialTracks = 0,
    this.trackCount = 0,
  });

  /// Artist name as shown on the card.
  final String name;

  /// Cover or avatar of one of the artist's tracks, when known.
  final String? artworkUrl;

  /// Number of official tracks found for the artist.
  final int officialTracks;

  /// Number of tracks found for the artist.
  final int trackCount;
}

/// Album or single derived from the current search results.
final class SearchAlbumHit {
  /// Creates an album hit.
  const SearchAlbumHit({
    required this.title,
    required this.artist,
    this.artworkUrl,
  });

  /// Album title.
  final String title;

  /// Primary artist of the album.
  final String artist;

  /// Native cover, when known.
  final String? artworkUrl;
}

/// Ranked result of the smart search.
final class SearchResults {
  /// Creates search results.
  const SearchResults({
    this.tracks = const <SourceTrack>[],
    this.artist,
    this.artists = const <SearchArtistHit>[],
    this.albums = const <SearchAlbumHit>[],
  });

  /// Ranked, de-duplicated tracks.
  final List<SourceTrack> tracks;

  /// Artist card shown when the query matches an artist name.
  final SearchArtistHit? artist;

  /// Distinct artists found among the tracks.
  final List<SearchArtistHit> artists;

  /// Distinct albums found among the tracks.
  final List<SearchAlbumHit> albums;

  /// `true` when nothing was found.
  bool get isEmpty => tracks.isEmpty && artist == null;
}

bool _artistNameMatchesQuery(String artist, String query) {
  final wanted = normalizeForMatch(query);
  if (wanted.isEmpty) return false;
  final full = normalizeForMatch(artist);
  if (full == wanted) return true;
  for (final part in splitArtists(artist)) {
    if (normalizeForMatch(part) == wanted) return true;
  }
  return false;
}

bool _artistQueryMatches(String artist, String query) {
  if (_artistNameMatchesQuery(artist, query)) return true;
  final wanted = normalizeForMatch(query);
  if (wanted.length < 3) return false;
  for (final part in splitArtists(artist)) {
    final name = normalizeForMatch(part);
    if (name.isEmpty) continue;
    if (name.contains(wanted) || wanted.contains(name)) return true;
  }
  return false;
}

String _displayArtist(String artist) {
  final parts = splitArtists(artist);
  if (parts.isNotEmpty) return parts.first.trim();
  return artist.trim();
}

String? _artworkOf(SourceTrack track) {
  final url = track.artworkUrl;
  if (url == null || url.isEmpty) return null;
  return url;
}

double _searchScore(SourceTrack track, String query) {
  final wanted = normalizeForMatch(query);
  var score = 0.0;
  if (isOfficialRelease(track)) score += 40;
  if (track.isOfficial) score += 8;
  if (track.isVerified) score += 4;
  if (track.isTopic) score += 4;
  if (hasReuploadMarkers(track)) score -= 35;
  if (_artistNameMatchesQuery(track.artist, query)) {
    score += 32;
  } else if (_artistQueryMatches(track.artist, query)) {
    score += 16;
  }
  final title = normalizeForMatch(track.title);
  if (title == wanted) {
    score += 14;
  } else if (title.contains(wanted) && wanted.isNotEmpty) {
    score += 6;
  }
  final album = normalizeForMatch(track.album ?? '');
  if (album.isNotEmpty && album == wanted) score += 10;
  score += math.min(14.0, math.log((track.playCount ?? 0) + 1) / math.ln2);
  return score;
}

int _compareRanked((SourceTrack, double) a, (SourceTrack, double) b) {
  final byScore = b.$2.compareTo(a.$2);
  if (byScore != 0) return byScore;
  final title = normalizeForMatch(a.$1.title)
      .compareTo(normalizeForMatch(b.$1.title));
  if (title != 0) return title;
  final artist = normalizeForMatch(a.$1.artist)
      .compareTo(normalizeForMatch(b.$1.artist));
  if (artist != 0) return artist;
  final source = a.$1.source.compareTo(b.$1.source);
  if (source != 0) return source;
  return a.$1.id.compareTo(b.$1.id);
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
  if (coverCandidate != coverCurrent) return coverCandidate;
  return candidate.source.compareTo(current.source) < 0;
}

/// Ranks and de-duplicates hits from both sources.
///
/// Official releases and tracks whose artist matches [query] rise to the top,
/// re-uploads drop below them, but no foreign artist is removed outright:
/// every distinct track stays available further down the list.
List<SourceTrack> rankSearchTracks(String query, Iterable<SourceTrack> input) {
  final byFingerprint = <String, SourceTrack>{};
  for (final track in input) {
    final key = trackFingerprint(track);
    if (normalizeForMatch(track.title).isEmpty) continue;
    final existing = byFingerprint[key];
    if (existing == null || _preferTrack(track, existing)) {
      byFingerprint[key] = track;
    }
  }
  final scored = <(SourceTrack, double)>[
    for (final track in byFingerprint.values)
      (track, _searchScore(track, query)),
  ]..sort(_compareRanked);
  return [for (final entry in scored) entry.$1];
}

SearchArtistHit? _artistCardFor(String query, List<SourceTrack> tracks) {
  final counts = <String, int>{};
  final officialCounts = <String, int>{};
  final names = <String, String>{};
  final covers = <String, String?>{};
  for (final track in tracks) {
    final display = _displayArtist(track.artist);
    if (display.isEmpty) continue;
    final key = normalizeForMatch(display);
    if (key.isEmpty) continue;
    names.putIfAbsent(key, () => display);
    counts[key] = (counts[key] ?? 0) + 1;
    if (isOfficialRelease(track)) {
      officialCounts[key] = (officialCounts[key] ?? 0) + 1;
    }
    if ((covers[key] ?? '').isEmpty) {
      covers[key] = _artworkOf(track);
    }
  }
  String? bestKey;
  var bestScore = -1;
  for (final key in counts.keys) {
    final display = names[key]!;
    if (!_artistNameMatchesQuery(display, query)) continue;
    final official = officialCounts[key] ?? 0;
    final total = counts[key] ?? 0;
    final score = official * 10 + total;
    if (score > bestScore ||
        (score == bestScore && bestKey != null && key.compareTo(bestKey) < 0)) {
      bestScore = score;
      bestKey = key;
    }
  }
  if (bestKey == null) return null;
  return SearchArtistHit(
    name: names[bestKey]!,
    artworkUrl: covers[bestKey],
    officialTracks: officialCounts[bestKey] ?? 0,
    trackCount: counts[bestKey] ?? 0,
  );
}

List<SearchArtistHit> _searchArtists(String query, List<SourceTrack> tracks) {
  final order = <String>[];
  final names = <String, String>{};
  final covers = <String, String?>{};
  final counts = <String, int>{};
  final official = <String, int>{};
  final scores = <String, double>{};
  for (final track in tracks) {
    final display = _displayArtist(track.artist);
    if (display.isEmpty) continue;
    final key = normalizeForMatch(display);
    if (key.isEmpty) continue;
    if (!names.containsKey(key)) {
      names[key] = display;
      order.add(key);
      covers[key] = _artworkOf(track);
      counts[key] = 0;
      official[key] = 0;
      scores[key] = 0;
    }
    counts[key] = counts[key]! + 1;
    if (isOfficialRelease(track)) official[key] = official[key]! + 1;
    scores[key] = scores[key]! + _searchScore(track, query);
    if ((covers[key] ?? '').isEmpty) covers[key] = _artworkOf(track);
  }
  order.sort((a, b) {
    final byOfficial = (official[b] ?? 0).compareTo(official[a] ?? 0);
    if (byOfficial != 0) return byOfficial;
    final byScore = (scores[b] ?? 0).compareTo(scores[a] ?? 0);
    if (byScore != 0) return byScore;
    final byCount = (counts[b] ?? 0).compareTo(counts[a] ?? 0);
    if (byCount != 0) return byCount;
    return a.compareTo(b);
  });
  return [
    for (final key in order)
      SearchArtistHit(
        name: names[key]!,
        artworkUrl: covers[key],
        officialTracks: official[key] ?? 0,
        trackCount: counts[key] ?? 0,
      ),
  ];
}

List<SearchAlbumHit> _searchAlbums(List<SourceTrack> tracks) {
  final seen = <String>{};
  final out = <SearchAlbumHit>[];
  for (final track in tracks) {
    final album = (track.album ?? '').trim();
    if (album.isEmpty) continue;
    final artist = _displayArtist(track.artist);
    final key = '${normalizeForMatch(album)}|${normalizeForMatch(artist)}';
    if (!seen.add(key)) continue;
    out.add(
      SearchAlbumHit(
        title: album,
        artist: artist,
        artworkUrl: _artworkOf(track),
      ),
    );
  }
  return out;
}

final class _SourceHits {
  const _SourceHits(this.tracks, this.error);

  final List<SourceTrack> tracks;
  final Object? error;
}

Future<_SourceHits> _loadSearchSource(
  Future<List<SourceTrack>> Function() load,
) async {
  try {
    return _SourceHits(await load().timeout(const Duration(seconds: 8)), null);
  } catch (error) {
    return _SourceHits(const <SourceTrack>[], error);
  }
}

/// Smart search across YouTube Music and SoundCloud.
///
/// One failing source never hides the results of the other; only when both
/// fail is the error reported so the retry button can be shown.
final searchResultsProvider = FutureProvider.autoDispose<SearchResults>((
  ref,
) async {
  final query = ref.watch(searchQueryProvider).trim();
  if (query.length < 2) return const SearchResults();
  final yt = ref.watch(searchYoutubeSourceProvider);
  final results = await Future.wait([
    _loadSearchSource(() => yt.searchTracks(query, limit: 25)),
    _loadSearchSource(() async {
      final sc = await ref
          .read(soundCloudSourceProvider.future)
          .timeout(const Duration(seconds: 5));
      return sc.searchTracks(query, limit: 25);
    }),
  ]);
  final combined = <SourceTrack>[for (final hit in results) ...hit.tracks];
  if (combined.isEmpty && results.every((hit) => hit.error != null)) {
    throw results.first.error!;
  }
  final tracks = rankSearchTracks(query, combined);
  return SearchResults(
    tracks: tracks,
    artist: _artistCardFor(query, tracks),
    artists: _searchArtists(query, tracks),
    albums: _searchAlbums(tracks),
  );
});
