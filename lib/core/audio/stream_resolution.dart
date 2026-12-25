import 'dart:async';

import 'package:spacesound/core/audio/audio_engine.dart';
import 'package:spacesound/core/config/network_limits.dart';

/// A resolved stream together with the source that produced it.
final class ResolvedStream {
  /// Creates a resolved stream.
  const ResolvedStream({
    required this.uri,
    required this.source,
    this.isVariant = false,
    this.isPreview = false,
    this.isHls = false,
    this.isExactMatch = true,
  });

  /// Playable URL handed to the audio engine.
  final Uri uri;

  /// Name of the source that answered (for example `youtube`, `rusmp3`).
  final String source;

  /// `true` when the URL is a Level 3 variant (remix/cover/live/edit)
  /// returned only because every clean source failed.
  final bool isVariant;

  /// `true` when the URL plays a short preview only (a 30-second SoundCloud
  /// Go+ fragment). Such a stream is the last fallback in the race.
  final bool isPreview;

  /// `true` when the URL is an HLS bridge, for example
  /// `playback.media-streaming.soundcloud.cloud` played through the local
  /// proxy. Such a bridge can stall, so the race holds it until a stable
  /// source answers and only then falls back to it.
  final bool isHls;

  /// `false` when the stream is a metadata match that is not exact, for
  /// example a RusMp3 hit with a different duration (level 2). The race holds
  /// such a stream only while a SoundCloud HLS attempt is still running.
  final bool isExactMatch;
}

/// Resolves a stream URL with an optional set of already failed sources.
///
/// [exclude] holds source names that failed to start or broke mid-stream;
/// the resolver must not return another URL from those sources.
typedef SourcedStreamResolver = Future<ResolvedStream> Function(
  TrackRef ref, {
  Set<String> exclude,
});

/// Caches a resolved stream (with its source name) for the next track.
final class SourcedStreamCache {
  /// Creates the cache around a real [resolve] function.
  SourcedStreamCache({
    required this.resolve,
    this.ttl = NetworkLimits.streamCacheTtl,
    this.log,
    this.maxEntries = 64,
  });

  /// Full resolve chain with source names.
  final SourcedStreamResolver resolve;

  /// How long a prefetched stream stays valid.
  final Duration ttl;

  /// Optional log sink.
  final void Function(String message)? log;

  /// Upper bound of cached entries.
  final int maxEntries;

  final Map<String, _CachedStream> _ready = <String, _CachedStream>{};
  final Map<String, Future<ResolvedStream>> _inFlight =
      <String, Future<ResolvedStream>>{};

  /// Number of ready entries, for tests and diagnostics.
  int get readyCount => _ready.length;

  /// Cache key for one source track.
  static String keyOf(TrackRef ref) => '${ref.source}:${ref.sourceId}';

  /// Resolves [ref] in the background and stores the result.
  ///
  /// Returns `true` when a fresh stream is ready in the cache and `false` when
  /// every source failed. A failed prefetch never interrupts the current
  /// track: the caller may silently drop the unavailable future queue item.
  Future<bool> prefetch(TrackRef ref) async {
    final key = keyOf(ref);
    final cached = _ready[key];
    if (cached != null && _isFresh(cached)) return true;
    final running = _inFlight[key];
    if (running != null) {
      try {
        await running;
        return true;
      } catch (_) {
        return false;
      }
    }
    final stopwatch = Stopwatch()..start();
    final future = resolve(ref, exclude: const <String>{});
    _inFlight[key] = future;
    try {
      final stream = await future;
      if (!identical(_inFlight[key], future)) return false;
      _ready[key] = _CachedStream(stream: stream, at: DateTime.now());
      _pruneReady();
      log?.call(
        'prefetch: ${ref.source}:${ref.sourceId} ready '
        'resolveMs=${stopwatch.elapsedMilliseconds} '
        'source=${stream.source} cacheHit=false',
      );
      return true;
    } catch (error) {
      log?.call(
        'prefetch: ${ref.source}:${ref.sourceId} failed '
        'resolveMs=${stopwatch.elapsedMilliseconds} '
        'source=${ref.source} cacheHit=false: $error',
      );
      return false;
    } finally {
      if (identical(_inFlight[key], future)) {
        _inFlight.remove(key)?.ignore();
      }
    }
  }

  /// Returns a stream for playback.
  ///
  /// A prefetched entry is consumed once. Any source named in [exclude] is
  /// skipped, so the caller can walk through every fallback source.
  Future<ResolvedStream> resolveForPlayback(
    TrackRef ref, {
    Set<String> exclude = const <String>{},
  }) async {
    final key = keyOf(ref);
    final waitWatch = Stopwatch()..start();
    if (exclude.isEmpty) {
      final running = _inFlight[key];
      if (running != null) {
        try {
          final stream = await running;
          if (identical(_inFlight[key], running)) {
            _ready.remove(key);
            _inFlight.remove(key)?.ignore();
            log?.call(
              'resolve cache: ${ref.source}:${ref.sourceId} '
              'resolveMs=${waitWatch.elapsedMilliseconds} '
              'source=${stream.source} cacheHit=false prefetch=awaited',
            );
            return stream;
          }
        } catch (_) {
          // The prefetch failed; resolve again below.
        }
      }
      final cached = _ready.remove(key);
      if (cached != null && _isFresh(cached)) {
        log?.call(
          'resolve cache: ${ref.source}:${ref.sourceId} '
          'resolveMs=${waitWatch.elapsedMilliseconds} '
          'source=${cached.stream.source} cacheHit=true',
        );
        return cached.stream;
      }
    } else {
      // Excluded sources invalidate any cached answer from those sources.
      final cached = _ready[key];
      if (cached != null) {
        if (exclude.contains(cached.stream.source)) {
          _ready.remove(key);
        } else if (_isFresh(cached)) {
          _ready.remove(key);
          return cached.stream;
        }
      }
    }
    final resolveWatch = Stopwatch()..start();
    final stream = await resolve(ref, exclude: exclude);
    log?.call(
      'resolve cache: ${ref.source}:${ref.sourceId} '
      'resolveMs=${resolveWatch.elapsedMilliseconds} '
      'source=${stream.source} cacheHit=false'
      '${exclude.isEmpty ? '' : ' exclude=${exclude.join(',')}'}',
    );
    return stream;
  }

  /// Drops a cached entry and forgets any in-flight prefetch.
  void invalidate(TrackRef ref) {
    final key = keyOf(ref);
    _ready.remove(key);
    _inFlight.remove(key)?.ignore();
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
  const _CachedStream({required this.stream, required this.at});

  final ResolvedStream stream;
  final DateTime at;
}
