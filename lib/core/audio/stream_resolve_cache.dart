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
    this.maxEntries = 64,
  });

  /// Full stream resolve chain (YouTube, mirrors, SoundCloud match).
  final Future<Uri> Function(TrackRef ref) resolve;

  /// How long a prefetched stream stays valid.
  final Duration ttl;

  /// Optional log sink for prefetch diagnostics.
  final void Function(String message)? log;

  /// Upper bound of cached prefetched streams.
  final int maxEntries;

  final Map<String, _CachedStream> _ready = <String, _CachedStream>{};
  final Map<String, Future<Uri>> _inFlight = <String, Future<Uri>>{};
  final Map<String, Stopwatch> _inFlightWatch = <String, Stopwatch>{};

  /// Number of ready entries, for tests and diagnostics.
  int get readyCount => _ready.length;

  /// Number of in-flight resolves, for tests and diagnostics.
  int get inFlightCount => _inFlight.length;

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
    _inFlightWatch[key] = stopwatch;
    try {
      final uri = await future;
      // An invalidated in-flight resolve must not repopulate the cache.
      if (!identical(_inFlight[key], future)) return;
      _ready[key] = _CachedStream(uri: uri, at: DateTime.now());
      _pruneReady();
      log?.call(
        'prefetch: ${ref.source}:${ref.sourceId} ready '
        'resolveMs=${stopwatch.elapsedMilliseconds} '
        'source=${_sourceOf(ref, uri)} cacheHit=false',
      );
    } catch (error) {
      log?.call(
        'prefetch: ${ref.source}:${ref.sourceId} failed '
        'resolveMs=${stopwatch.elapsedMilliseconds} '
        'source=${ref.source} cacheHit=false: $error',
      );
    } finally {
      if (identical(_inFlight[key], future)) {
        _inFlight.remove(key)?.ignore();
        _inFlightWatch.remove(key);
      }
    }
  }

  /// Returns the stream URI for playback.
  ///
  /// A prefetched entry is consumed once; a failed or expired entry falls back
  /// to a fresh [resolve] call.
  Future<Uri> resolveForPlayback(TrackRef ref) async {
    final key = keyOf(ref);
    final waitWatch = Stopwatch()..start();
    final running = _inFlight[key];
    if (running != null) {
      final prefetchWatch = _inFlightWatch[key];
      try {
        final uri = await running;
        if (identical(_inFlight[key], running)) {
          _ready.remove(key);
          _inFlight.remove(key)?.ignore();
          _inFlightWatch.remove(key);
          log?.call(
            'resolve cache: ${ref.source}:${ref.sourceId} '
            'resolveMs=${prefetchWatch?.elapsedMilliseconds ?? waitWatch.elapsedMilliseconds} '
            'source=${_sourceOf(ref, uri)} cacheHit=false prefetch=awaited '
            'waitMs=${waitWatch.elapsedMilliseconds}',
          );
          return uri;
        }
        // The entry was invalidated while waiting: resolve fresh below.
      } catch (_) {
        // The prefetch failed; resolve again below.
      }
    }
    final cached = _ready.remove(key);
    if (cached != null && _isFresh(cached)) {
      log?.call(
        'resolve cache: ${ref.source}:${ref.sourceId} '
        'resolveMs=${waitWatch.elapsedMilliseconds} '
        'source=${_sourceOf(ref, cached.uri)} cacheHit=true',
      );
      return cached.uri;
    }
    final resolveWatch = Stopwatch()..start();
    final uri = await resolve(ref);
    log?.call(
      'resolve cache: ${ref.source}:${ref.sourceId} '
      'resolveMs=${resolveWatch.elapsedMilliseconds} '
      'source=${_sourceOf(ref, uri)} cacheHit=false',
    );
    return uri;
  }

  /// Best-effort origin label for debug logs.
  static String _sourceOf(TrackRef ref, Uri uri) {
    final host = uri.host.toLowerCase();
    if (uri.scheme == 'file') return 'local';
    if (host == '127.0.0.1' || host == 'localhost') return 'hls-local';
    if (host.contains('soundcloud') || host.contains('sndcdn')) {
      return 'soundcloud';
    }
    if (host.contains('googlevideo') ||
        host.contains('youtube') ||
        host.contains('googleusercontent')) {
      return 'youtube';
    }
    if (host.contains('audius')) return 'audius';
    if (host.contains('piped')) return 'piped';
    if (host.contains('invidious')) return 'invidious';
    return host.isEmpty ? ref.source : host;
  }

  /// Drops a cached entry and forgets any in-flight prefetch, for example
  /// after a failed engine load, so the next resolve starts fresh.
  void invalidate(TrackRef ref) {
    final key = keyOf(ref);
    _ready.remove(key);
    _inFlight.remove(key)?.ignore();
    _inFlightWatch.remove(key);
  }

  bool _isFresh(_CachedStream entry) =>
      DateTime.now().difference(entry.at) < ttl;

  void _pruneReady() {
    final now = DateTime.now();
    _ready.removeWhere((_, entry) => now.difference(entry.at) >= ttl);
    while (_ready.length > maxEntries && _ready.isNotEmpty) {
      String? oldestKey;
      DateTime? oldestAt;
      for (final entry in _ready.entries) {
        if (oldestAt == null || entry.value.at.isBefore(oldestAt)) {
          oldestAt = entry.value.at;
          oldestKey = entry.key;
        }
      }
      if (oldestKey == null) break;
      _ready.remove(oldestKey);
    }
  }
}

final class _CachedStream {
  const _CachedStream({required this.uri, required this.at});

  final Uri uri;
  final DateTime at;
}
