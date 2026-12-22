import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:spacesound/core/audio/audio_engine.dart';
import 'package:spacesound/core/audio/just_audio_engine.dart';
import 'package:spacesound/core/audio/media_handler.dart';
import 'package:spacesound/core/audio/media_kit_engine.dart';
import 'package:spacesound/core/audio/stream_resolution.dart';
import 'package:spacesound/core/audio/transition_wake_lock.dart';
import 'package:spacesound/core/providers/app_providers.dart';
import 'package:spacesound/core/providers/settings_providers.dart';

/// Resolves a stream URL for a track. The source layer (step 6) overrides it.
final streamResolverProvider = Provider<StreamUriResolver>(
  (ref) =>
      (track) async => throw UnsupportedError(
        'Sources are not wired yet (phase 1, step 6): $track',
      ),
);

/// Source-aware stream resolver used by [PlaybackController].
///
/// The default wraps [streamResolverProvider] and treats the track source as
/// the only source, so tests that override only the URI resolver keep
/// working. `main()` overrides it with the full cached chain.
final sourcedStreamResolverProvider = Provider<SourcedStreamResolver>((ref) {
  return (track, {Set<String> exclude = const <String>{}}) async {
    if (exclude.contains(track.source)) {
      throw StateError(
        'No other audio source for ${track.source}:${track.sourceId}',
      );
    }
    try {
      final uri = await ref.read(streamResolverProvider)(track);
      return ResolvedStream(uri: uri, source: track.source);
    } on UnsupportedError {
      // Isolated controller tests use a fake engine and no real resolver.
      return ResolvedStream(
        uri: Uri.parse('spacesound://track/${track.source}/${track.sourceId}'),
        source: track.source,
      );
    }
  };
});

/// Background pre-resolve of an upcoming queue track.
///
/// Returns `true` when a playable stream is cached and `false` when no source
/// could resolve it. Overridden in `main()` with `SourcedStreamCache.prefetch`;
/// the default succeeds so unit tests need no network layer.
final streamPrefetcherProvider = Provider<Future<bool> Function(TrackRef)>(
  (ref) =>
      (track) async => true,
);

/// The only place that picks the audio engine (section 3.2).
///
/// Windows uses `media_kit`: the WinRT `just_audio_windows` plugin blocks the
/// UI thread when the stream URL changes. Android and iOS use `just_audio`.
final audioEngineProvider = Provider<AudioEngine>((ref) {
  final resolveStream = ref.watch(streamResolverProvider);
  void log(String message) {
    try {
      ref.read(loggerProvider).info(message);
    } catch (_) {
      // Logger may be absent in tests.
    }
  }

  final AudioEngine engine = Platform.isWindows
      ? MediaKitAudioEngine(
          resolveStream: resolveStream,
          proxy: ref.watch(proxyProvider),
          log: log,
        )
      : JustAudioEngine(resolveStream: resolveStream);
  ref.onDispose(engine.dispose);
  return engine;
});

/// System media handler. Initialized asynchronously in `main()` after the UI
/// starts; may be `null` until then (or if init fails/times out).
MediaHandler? _mediaHandler;

/// Updates the global handler once [AudioService.init] completes.
void setMediaHandler(MediaHandler? handler) => _mediaHandler = handler;

/// System media handler. `null` until background init completes.
final mediaHandlerProvider = Provider<MediaHandler?>((ref) => _mediaHandler);

/// Partial wake lock for the short Android track-transition window.
final transitionWakeLockProvider = Provider<TransitionWakeLock>(
  (ref) => PlatformTransitionWakeLock(),
);
