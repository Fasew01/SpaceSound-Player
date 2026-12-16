import 'dart:io';

import 'package:dio/dio.dart';
import 'package:spacesound/core/audio/audio_engine.dart';
import 'package:spacesound/core/audio/hls_proxy.dart';
import 'package:spacesound/features/sources/models/source_track.dart';
import 'package:spacesound/features/sources/music_source.dart';
import 'package:spacesound/features/sources/soundcloud/soundcloud_client.dart';

/// SoundCloud source: search and stream resolution for the player.
final class SoundCloudSource implements MusicSource {
  /// Creates the source. [proxy] bridges HLS streams through Dart.
  const SoundCloudSource({required this.client, required this.proxy, this.log});

  /// SoundCloud API client.
  final SoundCloudClient client;

  /// Local HLS bridge.
  final HlsProxy proxy;

  /// Optional log sink for stream diagnostics.
  final void Function(String message)? log;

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

  /// Resolves a playable address.
  ///
  /// Windows (libmpv) cannot open SoundCloud HLS playlists directly, so the
  /// plain progressive MP3 stream comes first. When only HLS exists, the
  /// playlist goes through the local bridge and the player talks to loopback.
  @override
  Future<Uri> resolveStream(TrackRef ref) => resolveStreamUrl(ref);

  /// Windows-aware stream resolution. Tries twice with a fresh `client_id`.
  Future<Uri> resolveStreamUrl(TrackRef ref) async {
    Object? lastError;
    for (var attempt = 0; attempt < 2; attempt++) {
      try {
        final playable = await client.resolvePlayable(
          ref,
          preferProgressive: Platform.isWindows,
        );
        final value = playable.toString();
        if (value.isEmpty) {
          throw StateError('SoundCloud returned an empty stream URL');
        }
        if (_isHls(playable)) {
          // Windows: libmpv cannot parse SoundCloud HLS playlists, so the
          // bridge joins the segments into one local MP4 file.
          if (Platform.isWindows) {
            final stopwatch = Stopwatch()..start();
            final local = await proxy.prepareProgressive(playable);
            if (local != null) {
              log?.call(
                'soundcloud: local file ready in '
                '${stopwatch.elapsedMilliseconds} ms for ${ref.sourceId}',
              );
              return local;
            }
            throw StateError('SoundCloud HLS track has no segments');
          }
          return proxy.bridge(playable);
        }
        return playable;
      } catch (error) {
        lastError = error;
        if (attempt == 0) {
          await client.clientId(refresh: true);
        }
      }
    }
    throw lastError ?? StateError('SoundCloud stream unavailable');
  }

  /// `true` for a playlist address. The path is checked without the query,
  /// because SoundCloud appends `client_id` and tokens to the URL.
  static bool _isHls(Uri uri) {
    final path = uri.path.toLowerCase();
    if (path.endsWith('.m3u8')) return true;
    return uri.toString().toLowerCase().contains('.m3u8');
  }
}
