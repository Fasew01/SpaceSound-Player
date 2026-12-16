import 'package:dio/dio.dart';
import 'package:spacesound/core/audio/audio_engine.dart';
import 'package:spacesound/features/my_space/domain/match_score.dart'
    show normalizeText;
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
    this.log,
  });

  /// SoundCloud search and stream source.
  final MusicSource soundCloud;

  /// Number of search hits to compare.
  final int limit;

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
    Object? lastError;
    for (final query in queries) {
      try {
        final stopwatch = Stopwatch()..start();
        final results = await soundCloud.searchTracks(query, limit: limit);
        final match = pickSoundCloudMatch(
          results,
          title: title,
          artist: artist,
          duration: ref.duration,
        );
        if (match == null) {
          log?.call(
            'soundcloud-match: "$query" no match in '
            '${stopwatch.elapsedMilliseconds} ms',
          );
          continue;
        }
        final uri = await soundCloud.resolveStream(match.ref);
        log?.call(
          'soundcloud-match: "$query" -> ${match.id} in '
          '${stopwatch.elapsedMilliseconds} ms',
        );
        return uri;
      } catch (error) {
        lastError = error;
      }
    }
    throw lastError ??
        StateError('No SoundCloud match for "$title" by "$artist"');
  }

  static bool _genericArtist(String artist) {
    final lower = artist.toLowerCase();
    return lower == 'youtube music' ||
        lower == 'youtube' ||
        lower == 'unknown' ||
        lower == 'unknown artist';
  }
}

/// Picks the SoundCloud hit that best matches the original track.
///
/// Previews are never picked. Title and artist matches add points; a similar
/// duration breaks ties between re-uploads of the same song.
SourceTrack? pickSoundCloudMatch(
  List<SourceTrack> candidates, {
  required String title,
  required String artist,
  Duration? duration,
  int minScore = 1,
}) {
  final wantedTitle = normalizeText(title);
  final wantedArtist = normalizeText(artist);
  final wantedWords = wantedTitle
      .split(' ')
      .where((word) => word.length > 2)
      .toSet();
  SourceTrack? best;
  var bestScore = minScore - 1;
  for (final candidate in candidates) {
    if (candidate.isPreview) continue;
    final candTitle = normalizeText(candidate.title);
    final candArtist = normalizeText(candidate.artist);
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
    if (score > bestScore) {
      bestScore = score;
      best = candidate;
    }
  }
  return best;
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
