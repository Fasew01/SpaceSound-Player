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

  /// Loads SoundCloud `/tracks/{id}/related` filtered for real music.
  Future<List<SourceTrack>> fetchRelated(String trackId, {int limit = 25}) =>
      client.fetchRelated(trackId, limit: limit);

  /// Loads a SoundCloud genre chart for the selected genre.
  Future<List<SourceTrack>> fetchGenreChart(String genre, {int limit = 25}) =>
      client.fetchGenreChart(genre, limit: limit);

  /// Resolves a playable address.
  ///
  /// Windows (libmpv) cannot open SoundCloud HLS playlists directly, so the
  /// plain progressive MP3 stream comes first. When only HLS exists, the
  /// playlist goes through the local streaming bridge, which returns at once
  /// and delivers bytes as the segments download.
  @override
  Future<Uri> resolveStream(TrackRef ref) => resolveStreamUrl(ref);

  /// Windows-aware stream resolution.
  ///
  /// `SoundCloudClient` already refreshes a stale `client_id` on 401/403, so
  /// no extra full web scrape is spent on unrelated failures.
  Future<Uri> resolveStreamUrl(TrackRef ref) async {
    final stopwatch = Stopwatch()..start();
    try {
      final playable = await client.resolvePlayable(
        ref,
        preferProgressive: true,
      );
      final value = playable.toString();
      if (value.isEmpty) {
        throw StateError('SoundCloud returned an empty stream URL');
      }
      if (_isHls(playable)) {
        if (Platform.isWindows) {
          final local = await proxy.prepareProgressive(playable);
          log?.call(
            'soundcloud: stream ready resolveMs=${stopwatch.elapsedMilliseconds} '
            'source=soundcloud cacheHit=${local.cacheHit} '
            'for ${ref.sourceId}',
          );
          return local.uri;
        }
        return proxy.bridge(playable);
      }
      log?.call(
        'soundcloud: stream ready resolveMs=${stopwatch.elapsedMilliseconds} '
        'source=soundcloud cacheHit=false for ${ref.sourceId}',
      );
      return playable;
    } catch (error) {
      log?.call(
        'soundcloud: stream failed resolveMs=${stopwatch.elapsedMilliseconds} '
        'source=soundcloud cacheHit=false for ${ref.sourceId}: $error',
      );
      rethrow;
    }
  }

  /// `true` for a playlist address. The path is checked without the query,
  /// because SoundCloud appends `client_id` and tokens to the URL.
  static bool _isHls(Uri uri) {
    final path = uri.path.toLowerCase();
    if (path.endsWith('.m3u8')) return true;
    return uri.toString().toLowerCase().contains('.m3u8');
  }
}
