import 'package:dio/dio.dart';
import 'package:spacesound/core/audio/audio_engine.dart';
import 'package:spacesound/features/sources/models/source_track.dart';
import 'package:spacesound/features/sources/music_source.dart';

/// Finds the same recording in another source by artist and title.
///
/// Used as a cross-source fallback (for example Audius for a YouTube track):
/// when [ref] belongs to another source, it searches [source] and picks the
/// closest track (title/artist match, duration ±6 s), then resolves it.
final class MetadataMatchSource implements MusicSource {
  /// Creates the matcher around [source].
  const MetadataMatchSource({required this.source, required this.sourceName});

  /// Source that actually searches and resolves streams.
  final MusicSource source;

  /// Name used in [TrackRef.source] for tracks of [source].
  final String sourceName;

  @override
  Future<List<SourceTrack>> searchTracks(
    String query, {
    int limit = 25,
    int offset = 0,
    CancelToken? cancelToken,
  }) => source.searchTracks(
    query,
    limit: limit,
    offset: offset,
    cancelToken: cancelToken,
  );

  @override
  Future<Uri> resolveStream(TrackRef ref) async {
    if (ref.source == sourceName) return source.resolveStream(ref);
    final title = ref.title?.trim() ?? '';
    final artist = ref.artist?.trim() ?? '';
    if (title.isEmpty && artist.isEmpty) {
      throw StateError('No metadata to match in $sourceName');
    }
    final query = title.isEmpty
        ? artist
        : artist.isEmpty
        ? title
        : '$artist $title';
    final results = await source.searchTracks(query, limit: 8);
    final match = pickMetadataMatch(
      results,
      title: title,
      artist: artist,
      duration: ref.duration,
    );
    if (match == null) {
      throw StateError(
        'No match for ${ref.source}:${ref.sourceId} in $sourceName',
      );
    }
    return source.resolveStream(match.ref);
  }

  /// Picks the best recording match. Duration must be within ±6 seconds when
  /// both sides know it.
  static SourceTrack? pickMetadataMatch(
    List<SourceTrack> tracks, {
    required String title,
    required String artist,
    Duration? duration,
  }) {
    String norm(String value) => value
        .toLowerCase()
        .replaceAll(RegExp(r'[\(\)\[\]\{\}]'), ' ')
        .replaceAll(RegExp(r'[^a-zа-яё0-9]+'), ' ')
        .trim()
        .replaceAll(RegExp(r'\s+'), ' ');
    final wantedTitle = norm(title);
    final wantedArtist = norm(artist);
    SourceTrack? best;
    var bestScore = -1;
    for (final track in tracks) {
      final candidateTitle = norm(track.title);
      if (candidateTitle.isEmpty) continue;
      final d = duration;
      if (d != null && d > Duration.zero && track.duration != null) {
        if ((track.duration!.inSeconds - d.inSeconds).abs() > 6) continue;
      }
      var score = 0;
      if (wantedTitle.isNotEmpty) {
        if (candidateTitle == wantedTitle) {
          score += 60;
        } else if (candidateTitle.contains(wantedTitle) ||
            wantedTitle.contains(candidateTitle)) {
          score += 35;
        } else {
          continue;
        }
      }
      final candidateArtist = norm(track.artist);
      if (wantedArtist.isNotEmpty) {
        if (candidateArtist == wantedArtist) {
          score += 30;
        } else if (candidateArtist.contains(wantedArtist) ||
            wantedArtist.contains(candidateArtist)) {
          score += 18;
        }
      }
      if (score > bestScore) {
        bestScore = score;
        best = track;
      }
    }
    return best;
  }
}
