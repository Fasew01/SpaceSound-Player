import 'package:dio/dio.dart';
import 'package:spacesound/core/audio/audio_engine.dart';
import 'package:spacesound/features/sources/models/source_track.dart';

/// Contract every music source implements (spec 10.3).
abstract interface class MusicSource {
  /// Searches tracks by a free-text query.
  Future<List<SourceTrack>> searchTracks(
    String query, {
    int limit,
    int offset,
    CancelToken? cancelToken,
  });

  /// Resolves a playable address for [ref].
  Future<Uri> resolveStream(TrackRef ref);
}
