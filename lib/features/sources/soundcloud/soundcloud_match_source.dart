import 'dart:async';

import 'package:dio/dio.dart';
import 'package:spacesound/core/audio/audio_engine.dart';
import 'package:spacesound/features/my_space/domain/match_score.dart'
    show isNonMusicTrack, normalizeText;
import 'package:spacesound/features/my_space/domain/track_fingerprint.dart'
    show hasReuploadMarkers;
import 'package:spacesound/features/sources/models/source_track.dart';
import 'package:spacesound/features/sources/music_source.dart';

/// Finds the same track in SoundCloud when its own source cannot play it.
///
/// A YouTube track that has no working stream (blocked network, dead mirrors)
/// must not be skipped. The resolver searches SoundCloud for
/// `"artist - title"`, picks the closest full track and plays that stream for
/// the original track.
final class SoundCloudMatchSource implements MusicSource {
  /// Creates the matcher around the [soundCloud] source.
  const SoundCloudMatchSource({
    required this.soundCloud,
    this.limit = 8,
    this.maxCandidates = 5,
    this.log,
  });

  /// SoundCloud search and stream source.
  final MusicSource soundCloud;

  /// Number of search hits to compare.
  final int limit;

  /// How many ranked hits are tried for real playback before moving on.
  final int maxCandidates;

  /// Optional log sink for match diagnostics.
  final void Function(String message)? log;

  @override
  Future<List<SourceTrack>> searchTracks(
    String query, {
    int limit = 25,
    int offset = 0,
    CancelToken? cancelToken,
  }) => soundCloud.searchTracks(
    query,
    limit: limit,
    offset: offset,
    cancelToken: cancelToken,
  );

  @override
  Future<Uri> resolveStream(TrackRef ref) async {
    if (ref.source == 'soundcloud') return soundCloud.resolveStream(ref);
    final title = ref.title?.trim() ?? '';
    final artist = ref.artist?.trim() ?? '';
    final queries = buildSoundCloudQueries(title: title, artist: artist);
    if (queries.isEmpty) {
      throw StateError('No track metadata for SoundCloud match of $ref');
    }
    // Search at most two query variants, one after another. The backup query
    // runs only when the primary found no usable match or its stream failed.
    final stopwatch = Stopwatch()..start();
    final triedIds = <String>{};
    Object? lastError;
    StackTrace? lastStack;
    for (final query in queries.take(2)) {
      final queryWatch = Stopwatch()..start();
      final List<SourceTrack> results;
      try {
        results = await soundCloud.searchTracks(query, limit: limit);
      } catch (error, stack) {
        lastError = error;
        lastStack = stack;
        log?.call(
          'soundcloud-match: "$query" failed in '
          '${queryWatch.elapsedMilliseconds} ms: $error',
        );
        continue;
      }
      // Try the top few ranked hits. The first result can be a Go+ track or
      // a track without playable transcodings; one dead hit must not stop
      // the match while a playable upload exists below it.
      final candidates = rankSoundCloudMatches(
        results,
        title: title,
        artist: artist,
        duration: ref.duration,
        maxCandidates: maxCandidates,
      );
      if (candidates.isEmpty) {
        log?.call(
          'soundcloud-match: "$query" no match in '
          '${queryWatch.elapsedMilliseconds} ms',
        );
        continue;
      }
      for (final match in candidates) {
        final idKey = '${match.source}:${match.id}';
        // Cut off duplicate hits already tried by an earlier query. Several
        // uploads from one artist are allowed: a Go+ hit from a profile must
        // not hide a playable upload by the same uploader.
        if (!triedIds.add(idKey)) continue;
        try {
          final uri = await soundCloud.resolveStream(match.ref);
          log?.call(
            'soundcloud-match: "$query" -> ${match.id} '
            'resolveMs=${stopwatch.elapsedMilliseconds} '
            'source=soundcloud-match cacheHit=false '
            'queryMs=${queryWatch.elapsedMilliseconds}',
          );
          return uri;
        } catch (error, stack) {
          lastError = error;
          lastStack = stack;
          log?.call(
            'soundcloud-match: "$query" candidate ${match.id} resolve '
            'failed in ${queryWatch.elapsedMilliseconds} ms: $error',
          );
        }
      }
    }
    if (lastError != null) {
      Error.throwWithStackTrace(lastError, lastStack ?? StackTrace.current);
    }
    throw StateError('No SoundCloud match for "$title" by "$artist"');
  }

  static bool _genericArtist(String artist) {
    final lower = artist.toLowerCase();
    return lower == 'youtube music' ||
        lower == 'youtube' ||
        lower == 'unknown' ||
        lower == 'unknown artist';
  }
}

final RegExp _spamCandidate = RegExp(
  r'\b(?:type\s+beat|free\s+(?:download|beat|type)|1\s*hour|10\s*hours?|'
  r'full\s+album|loop|podcast|reaction|tutorial|preset|sample\s+pack|'
  r'dj\s+set|mashup\s+pack|stems?)\b',
  caseSensitive: false,
);

final RegExp _reuploadRequest = RegExp(
  r'\b(?:remix|rmx|slowed|reverb|sped\s*up|speed\s*up|nightcore|live|'
  r'cover|acoustic|instrumental|karaoke)\b',
  caseSensitive: false,
);

/// Picks the SoundCloud hit that best matches the original track.
///
/// Previews, non-music clips and spam uploads are never picked. Reupload edits
/// are skipped unless the requested track itself is an edit. Title and artist
/// matches add points; a similar duration breaks ties between re-uploads of
/// the same song.
SourceTrack? pickSoundCloudMatch(
  List<SourceTrack> candidates, {
  required String title,
  required String artist,
  Duration? duration,
  int minScore = 1,
}) {
  final ranked = rankSoundCloudMatches(
    candidates,
    title: title,
    artist: artist,
    duration: duration,
    minScore: minScore,
    maxCandidates: 1,
  );
  return ranked.isEmpty ? null : ranked.first;
}

/// Returns the best SoundCloud hits, best first.
///
/// Uses the same filters and scoring as [pickSoundCloudMatch], but keeps up
/// to [maxCandidates] results so the caller can skip hits without a playable
/// stream (Go+ tracks, missing transcodings) instead of failing the match.
List<SourceTrack> rankSoundCloudMatches(
  List<SourceTrack> candidates, {
  required String title,
  required String artist,
  Duration? duration,
  int minScore = 1,
  int maxCandidates = 5,
}) {
  final wantedTitle = normalizeText(title);
  final wantedArtist = normalizeText(artist);
  final wantedIsEdit = _reuploadRequest.hasMatch(title);
  final wantedWords = wantedTitle
      .split(' ')
      .where((word) => word.length > 2)
      .toSet();
  final scored = <(int, int, SourceTrack)>[];
  final seenIds = <String>{};
  for (final candidate in candidates) {
    if (candidate.isPreview) continue;
    if (isNonMusicTrack(candidate)) continue;
    if (!seenIds.add('${candidate.source}:${candidate.id}')) continue;
    final candTitle = normalizeText(candidate.title);
    final candArtist = normalizeText(candidate.artist);
    final spammy =
        _spamCandidate.hasMatch(candidate.title) ||
        _spamCandidate.hasMatch(candidate.artist);
    if (spammy && !wantedIsEdit) continue;
    if (!wantedIsEdit && hasReuploadMarkers(candidate)) continue;
    var score = 0;
    if (wantedTitle.isNotEmpty) {
      if (candTitle == wantedTitle) {
        score += 6;
      } else if (candTitle.contains(wantedTitle) ||
          wantedTitle.contains(candTitle)) {
        score += 4;
      } else if (wantedWords.isNotEmpty) {
        final candWords = candTitle.split(' ').toSet();
        final shared = wantedWords.intersection(candWords).length;
        score += shared * 2;
      }
    }
    if (wantedArtist.isNotEmpty) {
      if (candArtist == wantedArtist) {
        score += 4;
      } else if (candArtist.contains(wantedArtist) ||
          wantedArtist.contains(candArtist)) {
        score += 2;
      } else {
        final wantedArtistWords = wantedArtist
            .split(' ')
            .where((word) => word.length > 2)
            .toSet();
        final candWords = candArtist.split(' ').toSet();
        score += wantedArtistWords.intersection(candWords).length;
      }
    }
    final candDuration = candidate.duration;
    if (duration != null && candDuration != null) {
      final diff = (duration.inSeconds - candDuration.inSeconds).abs();
      if (diff <= 5) {
        score += 3;
      } else if (diff <= 20) {
        score += 1;
      } else if (diff > 90) {
        score -= 2;
      }
    }
    if (score < minScore) continue;
    scored.add((score, scored.length, candidate));
  }
  scored.sort((a, b) {
    final byScore = b.$1.compareTo(a.$1);
    return byScore != 0 ? byScore : a.$2.compareTo(b.$2);
  });
  final limit = maxCandidates < 1 ? 1 : maxCandidates;
  return [for (final entry in scored.take(limit)) entry.$3];
}

/// Builds SoundCloud search queries for one track, best first.
///
/// The first query is `"artist - title"`. More variants help when the
/// YouTube title repeats the artist or carries brackets or concert notes.
List<String> buildSoundCloudQueries({
  required String title,
  required String artist,
}) {
  final rawTitle = title.trim();
  final rawArtist = artist.trim();
  if (rawTitle.isEmpty) return const <String>[];
  final out = <String>[];
  final seen = <String>{};
  void add(String value) {
    final trimmed = value.trim();
    if (trimmed.isEmpty) return;
    if (seen.add(trimmed.toLowerCase())) out.add(trimmed);
  }

  final genericArtist =
      rawArtist.isEmpty || SoundCloudMatchSource._genericArtist(rawArtist);
  final titleNorm = normalizeText(rawTitle);
  final artistNorm = normalizeText(rawArtist);
  if (!genericArtist &&
      artistNorm.isNotEmpty &&
      titleNorm.startsWith('$artistNorm ')) {
    // Title already starts with the artist: repeating it finds nothing.
    add(rawTitle);
    final parts = rawTitle.split(RegExp(r'\s+-\s+'));
    if (parts.length >= 2) {
      add('$rawArtist ${parts.skip(1).join(' - ')}');
      final others =
          parts
              .where(
                (part) =>
                    normalizeText(part).isNotEmpty &&
                    normalizeText(part) != artistNorm,
              )
              .toList()
            ..sort((a, b) => a.length.compareTo(b.length));
      if (others.isNotEmpty) add('$rawArtist ${others.first}');
    }
  } else {
    if (!genericArtist) add('$rawArtist - $rawTitle');
    add('$rawArtist $rawTitle');
  }
  final noBrackets = rawTitle
      .replaceAll(RegExp(r'[\(\[].*?[\)\]]'), ' ')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();
  if (noBrackets.isNotEmpty &&
      noBrackets.toLowerCase() != rawTitle.toLowerCase()) {
    if (!genericArtist) add('$rawArtist - $noBrackets');
    add(noBrackets);
  }
  add(rawTitle);
  return out;
}
