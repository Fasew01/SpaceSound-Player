import 'package:dio/dio.dart';
import 'package:spacesound/core/audio/audio_engine.dart';
import 'package:spacesound/features/sources/audius/audius_client.dart';
import 'package:spacesound/features/sources/models/source_track.dart';
import 'package:spacesound/features/sources/music_source.dart';

/// Audius source: search and stream resolution for the player.
final class AudiusSource implements MusicSource {
  /// Creates the source.
  const AudiusSource({required this.client});

  /// Audius API client.
  final AudiusClient client;

  @override
  Future<List<SourceTrack>> searchTracks(
    String query, {
    int limit = 25,
    int offset = 0,
    CancelToken? cancelToken,
  }) => client.searchTracks(
    query,
    limit: limit,
    offset: offset,
    cancelToken: cancelToken,
  );

  @override
  Future<Uri> resolveStream(TrackRef ref) => client.resolveStream(ref);
}

/// Aliases for compatibility.
typedef AudiusMusicSource = AudiusSource;
typedef AudiusProviderSource = AudiusSource;
