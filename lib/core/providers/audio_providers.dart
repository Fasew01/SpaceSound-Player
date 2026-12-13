import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:spacesound/core/audio/audio_engine.dart';
import 'package:spacesound/core/audio/just_audio_engine.dart';
import 'package:spacesound/core/audio/media_handler.dart';

/// Resolves a stream URL for a track. The source layer (step 6) overrides it.
final streamResolverProvider = Provider<StreamUriResolver>(
  (ref) =>
      (track) async => throw UnsupportedError(
        'Sources are not wired yet (phase 1, step 6): $track',
      ),
);

/// The only place that picks the audio engine (section 3.2).
final audioEngineProvider = Provider<AudioEngine>((ref) {
  final engine = JustAudioEngine(
    resolveStream: ref.watch(streamResolverProvider),
  );
  ref.onDispose(engine.dispose);
  return engine;
});


/// System media handler. Overridden in `main()`.
final mediaHandlerProvider = Provider<MediaHandler>(
  (ref) => throw StateError('mediaHandlerProvider is not overridden'),
);
