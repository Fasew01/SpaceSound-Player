import 'dart:async';

import 'package:dio/dio.dart';
import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:spacesound/core/audio/audio_engine.dart';
import 'package:spacesound/core/db/app_database.dart';
import 'package:spacesound/core/providers/audio_providers.dart';
import 'package:spacesound/core/providers/db_providers.dart';
import 'package:spacesound/core/providers/network_providers.dart';
import 'package:spacesound/core/providers/settings_providers.dart';
import 'package:spacesound/core/storage/settings_repository.dart';
import 'package:spacesound/features/player/playback_controller.dart';
import 'package:spacesound/features/sources/models/source_track.dart';
import 'package:spacesound/features/sources/music_source.dart';
import 'package:spacesound/features/sources/youtube/youtube_music_source.dart';

import 'fakes.dart';

/// Network adapter that never answers, like a blocked route without a VPN.
final class _HangingAdapter implements HttpClientAdapter {
  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<List<int>>? requestStream,
    Future<void>? cancelFuture,
  ) => Completer<ResponseBody>().future;

  @override
  void close({bool force = false}) {}
}

final class _FailingSource implements MusicSource {
  @override
  Future<List<SourceTrack>> searchTracks(
    String query, {
    int limit = 25,
    int offset = 0,
    CancelToken? cancelToken,
  }) async => const <SourceTrack>[];

  @override
  Future<Uri> resolveStream(TrackRef ref) async =>
      throw StateError('source is blocked');
}

final class _RusMp3Source implements MusicSource {
  int calls = 0;

  @override
  Future<List<SourceTrack>> searchTracks(
    String query, {
    int limit = 25,
    int offset = 0,
    CancelToken? cancelToken,
  }) async => const <SourceTrack>[];

  @override
  Future<Uri> resolveStream(TrackRef ref) async {
    calls++;
    return Uri.parse('https://rusmp3.example/${ref.sourceId}.mp3');
  }
}

void main() {
  test(
    'previous plays the past track through RusMp3 while YouTube hangs',
    () async {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      final settings = SettingsRepository(
        prefs: await SharedPreferences.getInstance(),
      );
      final db = AppDatabase(NativeDatabase.memory());
      final engine = FakeAudioEngine();
      final rusMp3 = _RusMp3Source();
      final container = ProviderContainer(
        overrides: [
          audioEngineProvider.overrideWithValue(engine),
          databaseProvider.overrideWithValue(db),
          settingsRepositoryProvider.overrideWithValue(settings),
          youtubeMusicSourceProvider.overrideWithValue(
            YouTubeMusicSource(
              dio: Dio()..httpClientAdapter = _HangingAdapter(),
            ),
          ),
          pipedSourceProvider.overrideWith((ref) async => _FailingSource()),
          invidiousSourceProvider.overrideWith((ref) async => _FailingSource()),
          soundCloudSourceProvider.overrideWith(
            (ref) async => _FailingSource(),
          ),
          rusMp3SourceProvider.overrideWith((ref) async => rusMp3),
          audiusSourceProvider.overrideWith((ref) async => _FailingSource()),
          sourcedStreamResolverProvider.overrideWith(
            (ref) => ref.read(sourcedStreamCacheProvider).resolveForPlayback,
          ),
          streamPrefetcherProvider.overrideWith(
            (ref) => ref.read(sourcedStreamCacheProvider).prefetch,
          ),
        ],
      );
      addTearDown(() async {
        await container.read(playbackProvider.notifier).shutdown();
        container.dispose();
        await db.close();
      });

      const tracks = [
        SourceTrack(
          source: 'youtube',
          id: 'prev-1',
          title: 'First Song',
          artist: 'Artist A',
          duration: Duration(seconds: 200),
        ),
        SourceTrack(
          source: 'youtube',
          id: 'prev-2',
          title: 'Second Song',
          artist: 'Artist B',
          duration: Duration(seconds: 200),
        ),
      ];

      final controller = container.read(playbackProvider.notifier);
      await controller.playAll(tracks);
      expect(container.read(playbackProvider).current?.id, 'prev-1');
      expect(
        engine.loadedUris.last.toString(),
        'https://rusmp3.example/prev-1.mp3',
      );

      // Let the background prefetch of the next track finish once the
      // current track is actually playing.
      engine.position.add(const Duration(milliseconds: 500));
      await Future<void>.delayed(const Duration(milliseconds: 700));
      await controller.next();
      expect(container.read(playbackProvider).current?.id, 'prev-2');
      expect(
        engine.loadedUris.last.toString(),
        'https://rusmp3.example/prev-2.mp3',
      );

      // Wait for the previous track to be warmed in the resolve cache.
      engine.position.add(const Duration(milliseconds: 500));
      await Future<void>.delayed(const Duration(milliseconds: 700));

      final watch = Stopwatch()..start();
      await controller.previous();
      watch.stop();

      final state = container.read(playbackProvider);
      expect(state.current?.id, 'prev-1');
      expect(state.pending, isFalse);
      expect(state.playing, isTrue);
      expect(state.error, isNull);
      expect(
        engine.loadedUris.last.toString(),
        'https://rusmp3.example/prev-1.mp3',
      );
      expect(watch.elapsed, lessThan(const Duration(seconds: 2)));
      expect(rusMp3.calls, greaterThanOrEqualTo(2));
    },
  );
}
