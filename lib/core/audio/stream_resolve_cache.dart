import 'dart:async';

import 'package:spacesound/core/audio/audio_engine.dart';
import 'package:spacesound/core/config/network_limits.dart';

/// Caches a resolved stream for the track that starts next.
///
/// The player calls [resolveForPlayback] for the current track. In the
/// background [prefetch] resolves the next queue track; when the track starts,
/// the cached URL is consumed once, so switching needs no network wait.
final class ResolvedStreamCache {
  /// Creates the cache around a real [resolve] function.
  ResolvedStreamCache({
    required this.resolve,
    this.ttl = NetworkLimits.streamCacheTtl,
    this.log,
  });

  /// Full stream resolve chain (YouTube, mirrors, SoundCloud match).
  final Future<Uri> Function(TrackRef ref) resolve;

  /// How long a prefetched stream stays valid.
  final Duration ttl;

  /// Optional log sink for prefetch diagnostics.
  final void Function(String message)? log;

  final Map<String, _CachedStream> _ready = <String, _CachedStream>{};
  final Map<String, Future<Uri>> _inFlight = <String, Future<Uri>>{};

  /// Cache key for one source track.
  static String keyOf(TrackRef ref) => '${ref.source}:${ref.sourceId}';

  /// Resolves [ref] in the background and stores the result for playback.
  ///
  /// Errors are logged and swallowed: a failed prefetch must never interrupt
  /// the current track. The next [resolveForPlayback] then resolves normally.
  Future<void> prefetch(TrackRef ref) async {
    final key = keyOf(ref);
    final cached = _ready[key];
    if (cached != null && _isFresh(cached)) return;
    if (_inFlight.containsKey(key)) return;
    final stopwatch = Stopwatch()..start();
    final future = resolve(ref);
    _inFlight[key] = future;
    try {
      final uri = await future;
      _ready[key] = _CachedStream(uri: uri, at: DateTime.now());
      log?.call(
        'prefetch: ${ref.source}:${ref.sourceId} ready in '
        '${stopwatch.elapsedMilliseconds} ms',
      );
    } catch (error) {
      log?.call(
        'prefetch: ${ref.source}:${ref.sourceId} failed in '
        '${stopwatch.elapsedMilliseconds} ms: $error',
      );
    } finally {
      if (identical(_inFlight[key], future)) _inFlight.remove(key)?.ignore();
    }
  }

  /// Returns the stream URI for playback.
  ///
  /// A prefetched entry is consumed once; a failed or expired entry falls back
  /// to a fresh [resolve] call.
  Future<Uri> resolveForPlayback(TrackRef ref) async {
    final key = keyOf(ref);
    final running = _inFlight[key];
    if (running != null) {
      final stopwatch = Stopwatch()..start();
      try {
        final uri = await running;
        _ready.remove(key);
        if (identical(_inFlight[key], running)) {
          _inFlight.remove(key)?.ignore();
        }
        log?.call(
          'resolve cache: ${ref.source}:${ref.sourceId} awaited prefetch in '
          '${stopwatch.elapsedMilliseconds} ms',
        );
        return uri;
      } catch (_) {
        // The prefetch failed; resolve again below.
      }
    }
    final cached = _ready.remove(key);
    if (cached != null && _isFresh(cached)) {
      log?.call('resolve cache: ${ref.source}:${ref.sourceId} hit');
      return cached.uri;
    }
    return resolve(ref);
  }

  /// Drops a cached entry, for example after a failed engine load.
  void invalidate(TrackRef ref) {
    final key = keyOf(ref);
    _ready.remove(key);
  }

  bool _isFresh(_CachedStream entry) =>
      DateTime.now().difference(entry.at) < ttl;
}

final class _CachedStream {
  const _CachedStream({required this.uri, required this.at});

  final Uri uri;
  final DateTime at;
}
