import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:spacesound/core/audio/audio_engine.dart';
import 'package:spacesound/core/audio/just_audio_engine.dart';
import 'package:spacesound/core/audio/media_handler.dart';
import 'package:spacesound/core/audio/media_kit_engine.dart';

/// Resolves a stream URL for a track. The source layer (step 6) overrides it.
final streamResolverProvider = Provider<StreamUriResolver>(
  (ref) =>
      (track) async => throw UnsupportedError(
        'Sources are not wired yet (phase 1, step 6): $track',
      ),
);

/// The only place that picks the audio engine (section 3.2).
///
/// Windows uses `media_kit`: the WinRT `just_audio_windows` plugin blocks the
/// UI thread when the stream URL changes. Android and iOS use `just_audio`.
final audioEngineProvider = Provider<AudioEngine>((ref) {
  final resolveStream = ref.watch(streamResolverProvider);
  final AudioEngine engine = Platform.isWindows
      ? MediaKitAudioEngine(resolveStream: resolveStream)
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
