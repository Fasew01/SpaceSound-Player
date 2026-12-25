import 'package:audio_service/audio_service.dart';
import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:spacesound/core/audio/media_handler.dart';
import 'package:spacesound/core/audio/stream_resolution.dart';
import 'package:spacesound/core/db/app_database.dart';
import 'package:spacesound/core/providers/audio_providers.dart';
import 'package:spacesound/core/providers/db_providers.dart';
import 'package:spacesound/features/player/playback_controller.dart';
import 'package:spacesound/features/sources/models/source_track.dart';
import 'package:spacesound/core/audio/audio_engine.dart';

import 'fakes.dart';

const _queue = [
  SourceTrack(
    source: 'youtube',
    id: '1',
    title: 'First',
    artist: 'A',
    duration: Duration(seconds: 200),
    artworkUrl: 'https://img.example/1.jpg',
  ),
  SourceTrack(
    source: 'youtube',
    id: '2',
    title: 'Second',
    artist: 'B',
    duration: Duration(seconds: 200),
  ),
];

Future<void> _until(bool Function() condition, {int timeoutMs = 1000}) async {
  final stopwatch = Stopwatch()..start();
  while (!condition()) {
    if (stopwatch.elapsedMilliseconds > timeoutMs) {
      throw StateError('condition not met in $timeoutMs ms');
    }
    await Future<void>.delayed(const Duration(milliseconds: 5));
  }
}

void main() {
  late FakeAudioEngine engine;
  late AppDatabase db;

  setUp(() {
    engine = FakeAudioEngine();
    db = AppDatabase(NativeDatabase.memory());
  });

  tearDown(() async {
    await db.close();
  });

  ProviderContainer make({
    required SourcedStreamResolver resolver,
    MediaHandler? handler,
  }) {
    final container = ProviderContainer(
      overrides: [
        audioEngineProvider.overrideWithValue(engine),
        databaseProvider.overrideWithValue(db),
        sourcedStreamResolverProvider.overrideWithValue(resolver),
        mediaHandlerProvider.overrideWithValue(handler),
      ],
    );
    addTearDown(container.dispose);
    return container;
  }

  group('Mid-stream recovery', () {
    test('resumes at the saved position from a fresh source', () async {
      final resolved = <String>[];
      Future<ResolvedStream> resolver(
        TrackRef ref, {
        Set<String> exclude = const <String>{},
      }) async {
        final source = exclude.contains('youtube') ? 'rusmp3' : 'youtube';
        resolved.add(source);
        return ResolvedStream(
          uri: Uri.parse('https://$source.example/${ref.sourceId}.mp3'),
          source: source,
        );
      }

      final container = make(resolver: resolver);
      final controller = container.read(playbackProvider.notifier);
      await controller.playAll(_queue);
      await _until(() => container.read(playbackProvider).playing);
      // Recovery is allowed only after the first 3 seconds of playback.
      await Future<void>.delayed(const Duration(milliseconds: 3100));
      engine.position.add(const Duration(seconds: 60));
      await Future<void>.delayed(const Duration(milliseconds: 20));
      engine.errors.add(StateError('stream broke'));
      await _until(
        () =>
            resolved.length >= 2 &&
            engine.startAts.isNotEmpty &&
            engine.startAts.last == const Duration(seconds: 60),
      );

      final state = container.read(playbackProvider);
      expect(state.current?.id, '1');
      expect(resolved, ['youtube', 'rusmp3']);
      expect(engine.loadedUris.last.toString(), 'https://rusmp3.example/1.mp3');
      expect(engine.startAts.last, const Duration(seconds: 60));
    });

    test(
      'a break right after recovery skips at once instead of looping',
      () async {
        final resolved = <String>[];
        Future<ResolvedStream> resolver(
          TrackRef ref, {
          Set<String> exclude = const <String>{},
        }) async {
          final source = exclude.contains('youtube') ? 'rusmp3' : 'youtube';
          resolved.add('${ref.sourceId}:$source');
          return ResolvedStream(
            uri: Uri.parse('https://$source.example/${ref.sourceId}.mp3'),
            source: source,
          );
        }

        final container = make(resolver: resolver);
        final controller = container.read(playbackProvider.notifier);
        await controller.playAll(_queue);
        await _until(() => container.read(playbackProvider).playing);
        await Future<void>.delayed(const Duration(milliseconds: 3100));
        engine.position.add(const Duration(seconds: 45));
        await Future<void>.delayed(const Duration(milliseconds: 20));
        engine.errors.add(StateError('first break'));
        await _until(
          () => resolved.length >= 2 && resolved.last.endsWith('rusmp3'),
        );
        await Future<void>.delayed(const Duration(milliseconds: 100));

        // The stream breaks within 3 seconds after the recovery: the track is
        // marked unavailable and playback moves to the next queue track.
        final before = resolved.length;
        engine.errors.add(StateError('second break'));
        await _until(() => container.read(playbackProvider).current?.id == '2');
        await Future<void>.delayed(const Duration(milliseconds: 50));

        expect(resolved.length, before + 1);
        expect(resolved.last, '2:youtube');
        expect(
          engine.loadedUris.last.toString(),
          'https://youtube.example/2.mp3',
        );
      },
    );

    test('tries at most two recovery sources then skips the track', () async {
      final resolved = <String>[];
      Future<ResolvedStream> resolver(
        TrackRef ref, {
        Set<String> exclude = const <String>{},
      }) async {
        final String source;
        if (exclude.isEmpty) {
          source = 'youtube';
        } else if (!exclude.contains('rusmp3')) {
          source = 'rusmp3';
        } else {
          source = 'audius';
        }
        resolved.add('${ref.sourceId}:$source');
        return ResolvedStream(
          uri: Uri.parse('https://$source.example/${ref.sourceId}.mp3'),
          source: source,
        );
      }

      engine.failUris.addAll({
        'https://rusmp3.example/1.mp3',
        'https://audius.example/1.mp3',
      });
      final container = make(resolver: resolver);
      final controller = container.read(playbackProvider.notifier);
      await controller.playAll(_queue);
      await _until(() => container.read(playbackProvider).playing);
      await Future<void>.delayed(const Duration(milliseconds: 3100));
      engine.errors.add(StateError('stream broke'));
      await _until(
        () =>
            container.read(playbackProvider).current?.id == '2' &&
            resolved.contains('2:youtube'),
      );
      await Future<void>.delayed(const Duration(milliseconds: 100));

      final track1Calls = resolved.where((entry) => entry.startsWith('1:'));
      // Initial source + exactly two recovery attempts.
      expect(track1Calls.toList(), ['1:youtube', '1:rusmp3', '1:audius']);
      expect(container.read(playbackProvider).current?.id, '2');
      expect(
        engine.loadedUris.last.toString(),
        'https://youtube.example/2.mp3',
      );
    });
  });

  group('Buffering grace', () {
    test(
      'a started track gets a quiet seek retry instead of skipping at once',
      () async {
        final resolved = <String>[];
        Future<ResolvedStream> resolver(
          TrackRef ref, {
          Set<String> exclude = const <String>{},
        }) async {
          final source = exclude.contains('youtube') ? 'rusmp3' : 'youtube';
          resolved.add(source);
          return ResolvedStream(
            uri: Uri.parse('https://$source.example/${ref.sourceId}.mp3'),
            source: source,
          );
        }

        final container = make(resolver: resolver);
        final controller = container.read(playbackProvider.notifier);
        await controller.playAll(_queue);
        await _until(() => container.read(playbackProvider).playing);
        // The track is already audible; emit a transient buffering error.
        engine.position.add(const Duration(milliseconds: 1200));
        await Future<void>.delayed(const Duration(milliseconds: 20));
        engine.errors.add(StateError('buffering stalled'));
        await Future<void>.delayed(const Duration(milliseconds: 50));

        // No instant skip to the next track.
        final state = container.read(playbackProvider);
        expect(state.current?.id, '1');
        expect(state.playing, isTrue);
        expect(engine.loaded, hasLength(1));
        expect(resolved, ['youtube']);

        await _until(() => engine.seeks.isNotEmpty);
        expect(engine.seeks.last, const Duration(milliseconds: 1200));
        expect(container.read(playbackProvider).current?.id, '1');
        await controller.shutdown();
      },
    );

    test('a fatal 404 error skips the started track immediately', () async {
      Future<ResolvedStream> resolver(
        TrackRef ref, {
        Set<String> exclude = const <String>{},
      }) async => ResolvedStream(
        uri: Uri.parse('https://youtube.example/${ref.sourceId}.mp3'),
        source: 'youtube',
      );

      final container = make(resolver: resolver);
      final controller = container.read(playbackProvider.notifier);
      await controller.playAll(_queue);
      await _until(() => container.read(playbackProvider).playing);
      engine.position.add(const Duration(milliseconds: 1200));
      await Future<void>.delayed(const Duration(milliseconds: 20));
      engine.errors.add(StateError('HTTP 404 Not Found'));
      await _until(
        () =>
            container.read(playbackProvider).current?.id == '2' &&
            engine.loaded.length >= 2,
      );
      expect(container.read(playbackProvider).current?.id, '2');
      expect(engine.seeks, isEmpty);
    });
  });

  group('Start watchdog', () {
    test('a source that does not start in 3 seconds is replaced', () async {
      engine.silentPlay = true;
      final resolved = <String>[];
      Future<ResolvedStream> resolver(
        TrackRef ref, {
        Set<String> exclude = const <String>{},
      }) async {
        final source = exclude.contains('youtube') ? 'rusmp3' : 'youtube';
        resolved.add(source);
        return ResolvedStream(
          uri: Uri.parse('https://$source.example/${ref.sourceId}.mp3'),
          source: source,
        );
      }

      final container = make(resolver: resolver);
      final controller = container.read(playbackProvider.notifier);
      await controller.playAll([_queue.first]);
      await _until(() => resolved.length == 1);
      await _until(
        () =>
            resolved.length == 2 &&
            engine.loadedUris.length >= 2 &&
            engine.loadedUris.last.toString().contains('rusmp3'),
        timeoutMs: 4000,
      );

      expect(resolved, ['youtube', 'rusmp3']);
      expect(engine.loadedUris.last.toString(), 'https://rusmp3.example/1.mp3');
      expect(container.read(playbackProvider).current?.id, '1');
      expect(container.read(playbackProvider).connectionLost, isFalse);
    });
  });

  group('Media handler', () {
    test('updates mediaItem on track change and auto-advance', () async {
      final handler = MediaHandler(
        onPlay: () async {},
        onPause: () async {},
        onNext: () async {},
        onPrevious: () async {},
        onSeek: (_) async {},
      );
      Future<ResolvedStream> resolver(
        TrackRef ref, {
        Set<String> exclude = const <String>{},
      }) async => ResolvedStream(
        uri: Uri.parse('https://youtube.example/${ref.sourceId}.mp3'),
        source: 'youtube',
      );

      final container = make(resolver: resolver, handler: handler);
      final controller = container.read(playbackProvider.notifier);
      await controller.playAll(_queue);
      await _until(() => container.read(playbackProvider).playing);

      expect(handler.mediaItem.value?.title, 'First');
      expect(handler.mediaItem.value?.artist, 'A');
      expect(
        handler.mediaItem.value?.artUri.toString(),
        'https://img.example/1.jpg',
      );
      expect(handler.playbackState.value.playing, isTrue);

      engine.completed.add(null);
      await _until(() => container.read(playbackProvider).current?.id == '2');
      await _until(() => handler.mediaItem.value?.title == 'Second');

      expect(handler.mediaItem.value?.id, 'youtube:2');
      expect(handler.playbackState.value.playing, isTrue);

      await controller.toggleLike();
      final controls = handler.playbackState.value.controls;
      expect(controls.first.label, 'Unlike');
      expect(controls.first.action, MediaAction.custom);
    });

    test(
      'auto-advance republishes a ready playing state after the new track',
      () async {
        final handler = MediaHandler(
          onPlay: () async {},
          onPause: () async {},
          onNext: () async {},
          onPrevious: () async {},
          onSeek: (_) async {},
        );
        Future<ResolvedStream> resolver(
          TrackRef ref, {
          Set<String> exclude = const <String>{},
        }) async => ResolvedStream(
          uri: Uri.parse('https://youtube.example/${ref.sourceId}.mp3'),
          source: 'youtube',
        );

        final container = make(resolver: resolver, handler: handler);
        final controller = container.read(playbackProvider.notifier);
        await controller.playAll(_queue);
        await _until(() => container.read(playbackProvider).playing);
        expect(handler.mediaItem.value?.title, 'First');

        // Automatic track change when the first track ends.
        engine.completed.add(null);
        await _until(() => container.read(playbackProvider).current?.id == '2');
        await _until(() => handler.mediaItem.value?.title == 'Second');
        await Future<void>.delayed(const Duration(milliseconds: 20));

        // A delayed pause from the native preloaded-item switch must not
        // flip the media session back to Play.
        engine.playing.add(false);
        await Future<void>.delayed(const Duration(milliseconds: 20));

        final afterAdvance = handler.playbackState.value;
        expect(afterAdvance.playing, isTrue);
        expect(afterAdvance.processingState, AudioProcessingState.ready);
        expect(afterAdvance.speed, 1.0);
        expect(
          afterAdvance.updatePosition,
          container.read(playbackProvider).position,
        );

        // Progress keeps moving with the real engine position.
        engine.position.add(const Duration(seconds: 2));
        await Future<void>.delayed(const Duration(milliseconds: 20));
        final withProgress = handler.playbackState.value;
        expect(withProgress.playing, isTrue);
        expect(withProgress.updatePosition, const Duration(seconds: 2));
        expect(container.read(playbackProvider).playing, isTrue);
      },
    );
  });
}
