import 'package:dio/dio.dart';
import 'package:spacesound/core/audio/audio_engine.dart';
import 'package:spacesound/core/config/network_limits.dart';
import 'package:spacesound/features/sources/models/source_track.dart';
import 'package:spacesound/features/sources/music_source.dart';

/// A source that tries several [MusicSource]s in order.
///
/// Used for the `SoundCloud -> Audius` fallback chain and for the source
/// priority chosen in settings.
final class FallbackMusicSource implements MusicSource {
  /// Creates the source. [sources] is tried in order.
  const FallbackMusicSource(
    this.sources, {
    this.timeout = NetworkLimits.streamResolveTimeout,
  });

  /// Ordered sources.
  final List<MusicSource> sources;

  /// Timeout for each [resolveStream] attempt.
  final Duration timeout;

  @override
  Future<List<SourceTrack>> searchTracks(
    String query, {
    int limit = 25,
    int offset = 0,
    CancelToken? cancelToken,
  }) async {
    Object? lastError;
    for (final source in sources) {
      try {
        final result = await source.searchTracks(
          query,
          limit: limit,
          offset: offset,
          cancelToken: cancelToken,
        );
        if (result.isNotEmpty) return result;
      } catch (error) {
        lastError = error;
      }
    }
    if (lastError != null) throw lastError;
    return const <SourceTrack>[];
  }

  @override
  Future<Uri> resolveStream(TrackRef ref) async {
    Object? lastError;
    for (final source in sources) {
      try {
        return await source.resolveStream(ref).timeout(timeout);
      } catch (error) {
        lastError = error;
      }
    }
    throw lastError ??
        StateError('No source could resolve ${ref.source}:${ref.sourceId}');
  }
}

/// Alias.
typedef CompositeMusicSource = FallbackMusicSource;
typedef SourceFallbackChain = FallbackMusicSource;
