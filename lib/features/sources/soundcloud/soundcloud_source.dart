import 'package:dio/dio.dart';
import 'package:spacesound/core/audio/audio_engine.dart';
import 'package:spacesound/core/audio/hls_proxy.dart';
import 'package:spacesound/features/sources/models/source_track.dart';
import 'package:spacesound/features/sources/music_source.dart';
import 'package:spacesound/features/sources/soundcloud/soundcloud_client.dart';

/// SoundCloud source: search and stream resolution for the player.
final class SoundCloudSource implements MusicSource {
  /// Creates the source. [proxy] bridges HLS streams through Dart.
  const SoundCloudSource({required this.client, required this.proxy});

  /// SoundCloud API client.
  final SoundCloudClient client;

  /// Local HLS bridge.
  final HlsProxy proxy;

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

  /// Resolves a playable address. HLS goes through the local bridge, so the
  /// player never talks to SoundCloud and the route stays the same.
  @override
  Future<Uri> resolveStream(TrackRef ref) async {
    final playable = await client.resolvePlayable(ref);
    if (playable.path.toLowerCase().endsWith('.m3u8')) {
      return proxy.bridge(playable);
    }
    return playable;
  }
}
