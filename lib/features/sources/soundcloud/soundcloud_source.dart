import 'dart:io';

import 'package:dio/dio.dart';
import 'package:spacesound/core/audio/audio_engine.dart';
import 'package:spacesound/core/audio/hls_proxy.dart';
import 'package:spacesound/core/network/host_cooldown.dart';
import 'package:spacesound/features/sources/models/source_track.dart';
import 'package:spacesound/features/sources/music_source.dart';
import 'package:spacesound/features/sources/soundcloud/soundcloud_client.dart';

/// SoundCloud source: search and stream resolution for the player.
final class SoundCloudSource
    implements MusicSource, PreviewAwareStreamSource, DetailedStreamSource {
  /// Creates the source. [proxy] bridges HLS streams through Dart.
  SoundCloudSource({
    required this.client,
    required this.proxy,
    this.log,
    HostCooldownRegistry? cooldown,
  }) : cooldown = cooldown ?? soundCloudHostCooldown;

  /// SoundCloud API client.
  final SoundCloudClient client;

  /// Local HLS bridge.
  final HlsProxy proxy;

  /// Optional log sink for stream diagnostics.
  final void Function(String message)? log;

  /// Shared host cooldown registry.
  final HostCooldownRegistry cooldown;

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

  /// Windows-aware stream resolution that also reports a Go+ preview.
  ///
  /// A 30-second `SNIP` fragment must never win the race while a full track
  /// from RusMp3 or YouTube is still loading, so the flag travels with the
  /// resolved URL.
  @override
  Future<({Uri uri, bool isPreview})> resolveStreamInfo(TrackRef ref) async {
    final details = await resolveStreamDetails(ref);
    return (uri: details.uri, isPreview: details.isPreview);
  }

  /// Resolves the stream and reports a preview and an HLS bridge stream.
  ///
  /// The race holds an HLS bridge until a stable source (for example an exact
  /// RusMp3 level 1 hit) answers, because the SoundCloud HLS host can stall.
  @override
  Future<({Uri uri, bool isPreview, bool isHls})> resolveStreamDetails(
    TrackRef ref,
  ) async {
    final stopwatch = Stopwatch()..start();
    final playable = await client.resolvePlayableInfo(
      ref,
      preferProgressive: true,
    );
    if (playable.isPreview) {
      log?.call(
        'soundcloud: preview (Go+ SNIP) for ${ref.sourceId}, '
        'kept as the last fallback',
      );
    }
    final isHls = _isHls(playable.uri);
    if (isHls) {
      log?.call(
        'soundcloud: HLS stream ${playable.uri.host} for ${ref.sourceId}, '
        'held until a stable source answers',
      );
    }
    return (
      uri: await _bridge(playable.uri, ref, stopwatch),
      isPreview: playable.isPreview,
      isHls: isHls,
    );
  }

  /// Windows-aware stream resolution.
  ///
  /// `SoundCloudClient` already refreshes a stale `client_id` on 401/403, so
  /// no extra full web scrape is spent on unrelated failures.
  Future<Uri> resolveStreamUrl(TrackRef ref) async =>
      (await resolveStreamInfo(ref)).uri;

  Future<Uri> _bridge(Uri playable, TrackRef ref, Stopwatch stopwatch) async {
    try {
      final value = playable.toString();
      if (value.isEmpty) {
        throw StateError('SoundCloud returned an empty stream URL');
      }
      if (_isHls(playable)) {
        // Never bridge HLS through a host that already stalled with a receive
        // timeout: fail fast so the source cascade moves straight to RusMp3.
        if (cooldown.isCoolingUri(playable)) {
          log?.call(
            'soundcloud: ${playable.host} cooling, skipping HLS for '
            '${ref.sourceId}',
          );
          throw StateError(
            'SoundCloud HLS host ${playable.host} is in cooldown',
          );
        }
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
