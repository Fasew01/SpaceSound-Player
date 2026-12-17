import 'dart:async';

import 'package:dio/dio.dart';
import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:spacesound/core/audio/audio_engine.dart';
import 'package:spacesound/core/db/app_database.dart';
import 'package:spacesound/core/db/library_repository.dart';
import 'package:spacesound/core/providers/audio_providers.dart';
import 'package:spacesound/core/providers/db_providers.dart';
import 'package:spacesound/features/my_space/domain/taste_profile.dart';
import 'package:spacesound/features/my_space/presentation/my_space_controller.dart';
import 'package:spacesound/features/my_space/presentation/recommendation_sources.dart';
import 'package:spacesound/features/player/listen_tracker.dart';
import 'package:spacesound/features/player/playback_controller.dart';
import 'package:spacesound/features/sources/music_source.dart';
import 'package:spacesound/features/sources/models/source_track.dart';

import 'fakes.dart';

SourceTrack _track(String id, String artist) => SourceTrack(
  source: 'youtube',
  id: id,
  title: 'Track $id',
  artist: artist,
  duration: const Duration(seconds: 200),
  playCount: 5000000,
  isOfficial: true,
);

final class _CatalogSource implements MusicSource {
  _CatalogSource(this.tracks);

  final List<SourceTrack> tracks;

  @override
  Future<List<SourceTrack>> searchTracks(
    String query, {
    int limit = 25,
    int offset = 0,
    CancelToken? cancelToken,
  }) async => tracks.skip(offset).take(limit).toList();

  @override
  Future<Uri> resolveStream(TrackRef ref) async =>
      Uri.parse('http://127.0.0.1:1/stream.m3u8');
}

final class _SlowRaceSource implements MusicSource {
  final Completer<List<SourceTrack>> first = Completer<List<SourceTrack>>();
  final Completer<List<SourceTrack>> second = Completer<List<SourceTrack>>();
  int calls = 0;

  @override
  Future<List<SourceTrack>> searchTracks(
    String query, {
    int limit = 25,
    int offset = 0,
    CancelToken? cancelToken,
  }) {
    calls++;
    if (calls == 1) return first.future;
    return second.future;
  }

  @override
  Future<Uri> resolveStream(TrackRef ref) async =>
      Uri.parse('http://127.0.0.1:1/stream.m3u8');
}

Future<void> _settle() async {
  for (var i = 0; i < 30; i++) {
    await Future<void>.delayed(Duration.zero);
  }
}

void main() {
  late AppDatabase db;

  setUp(() {
    db = AppDatabase(NativeDatabase.memory());
  });

  tearDown(() async {
    await db.close();
  });

  test(
    'like keeps the current and pre-resolved next track, rebuilds the tail',
    () async {
      final engine = FakeAudioEngine();
      final catalog = <SourceTrack>[
        for (var i = 0; i < 12; i++) _track('fresh$i', 'Fresh Artist $i'),
      ];
      final container = ProviderContainer(
        overrides: [
          databaseProvider.overrideWithValue(db),
          audioEngineProvider.overrideWithValue(engine),
          recommendationSourcesProvider.overrideWith(
            (ref) async => RecommendationSources([
              RecommendationSourceEntry(
                kind: RecommendationSourceKind.youtubeMusic,
                source: _CatalogSource(catalog),
              ),
            ]),
          ),
        ],
      );
      addTearDown(container.dispose);
      final queue = <SourceTrack>[
        _track('q0', 'Artist 0'),
        _track('q1', 'Artist 1'),
        _track('q2', 'Artist 2'),
        _track('q3', 'Artist 3'),
        _track('q4', 'Artist 4'),
        _track('q5', 'Artist 5'),
      ];
      final playback = container.read(playbackProvider.notifier);
      final mySpace = container.read(mySpaceProvider.notifier);
      await playback.playAll(queue, index: 0, wave: true);
      expect(container.read(playbackProvider).queue[1].id, 'q1');
      final loadsBefore = engine.loaded.length;

      // Persist the like and apply the reactive update.
      await LikesRepository(db).toggle(queue.first);
      await mySpace.handleLike(queue.first, liked: true);
      await _settle();

      final state = container.read(playbackProvider);
      expect(state.current?.id, 'q0');
      expect(state.playing, isTrue);
      expect(state.queue[1].id, 'q1', reason: 'pre-resolved next stays');
      expect(state.queue[2].id, isNot('q2'));
      expect(state.queue.any((t) => t.id.startsWith('fresh')), isTrue);
      expect(state.queue.length, lessThanOrEqualTo(6));
      expect(engine.loaded.length, loadsBefore);
      expect(
        container.read(tasteStoreProvider).artistWeight('Artist 0'),
        greaterThan(0),
      );
    },
  );

  test(
    'dislike removes duplicates from the tail and skips without a pause',
    () async {
      final engine = FakeAudioEngine();
      final container = ProviderContainer(
        overrides: [
          databaseProvider.overrideWithValue(db),
          audioEngineProvider.overrideWithValue(engine),
          recommendationSourcesProvider.overrideWith(
            (ref) async => RecommendationSources([
              RecommendationSourceEntry(
                kind: RecommendationSourceKind.youtubeMusic,
                source: _CatalogSource(const []),
              ),
            ]),
          ),
        ],
      );
      addTearDown(container.dispose);
      final disliked = _track('a1', 'Artist A');
      const reupload = SourceTrack(
        source: 'youtube',
        id: 'a2',
        title: 'Track a1 (Official Audio)',
        artist: 'Artist A',
        duration: Duration(seconds: 200),
        playCount: 5000000,
      );
      final b = _track('b1', 'Artist B');
      final c = _track('c1', 'Artist C');
      final playback = container.read(playbackProvider.notifier);
      await playback.playAll([disliked, reupload, b, c], index: 0, wave: true);

      await playback.toggleDislike();
      await _settle();

      final state = container.read(playbackProvider);
      expect(state.current?.id, 'b1');
      expect(state.queue.map((t) => t.id), isNot(contains('a1')));
      expect(state.queue.map((t) => t.id), isNot(contains('a2')));
      expect(engine.loaded.last.sourceId, 'b1');
    },
  );

  test('stale rebuild results cannot overwrite the newest queue', () async {
    final engine = FakeAudioEngine();
    final source = _SlowRaceSource();
    final container = ProviderContainer(
      overrides: [
        databaseProvider.overrideWithValue(db),
        audioEngineProvider.overrideWithValue(engine),
        recommendationSourcesProvider.overrideWith(
          (ref) async => RecommendationSources([
            RecommendationSourceEntry(
              kind: RecommendationSourceKind.youtubeMusic,
              source: source,
            ),
          ]),
        ),
      ],
    );
    addTearDown(container.dispose);
    final queue = <SourceTrack>[
      _track('q0', 'Artist 0'),
      _track('q1', 'Artist 1'),
      _track('q2', 'Artist 2'),
    ];
    final playback = container.read(playbackProvider.notifier);
    final mySpace = container.read(mySpaceProvider.notifier);
    await playback.playAll(queue, index: 0, wave: true);

    final oldTracks = [for (var i = 0; i < 5; i++) _track('old$i', 'Old $i')];
    final newTracks = [for (var i = 0; i < 5; i++) _track('new$i', 'New $i')];
    // First rebuild waits on the slow source; a second action invalidates it.
    final first = mySpace.requestTailRebuild(reason: 'like');
    while (source.calls < 1) {
      await Future<void>.delayed(Duration.zero);
    }
    final second = mySpace.requestTailRebuild(reason: 'dislike');
    await _settle();
    source.first.complete(oldTracks);
    while (source.calls < 2) {
      await Future<void>.delayed(Duration.zero);
    }
    source.second.complete(newTracks);
    await Future.wait([first, second]);
    await _settle();

    final tail = container
        .read(playbackProvider)
        .queue
        .skip(1)
        .map((t) => t.id)
        .toList();
    expect(tail.any((id) => id.startsWith('new')), isTrue);
    expect(tail.any((id) => id.startsWith('old')), isFalse);
  });

  test(
    'listening signals update weights and the guard blocks the 25% penalty',
    () async {
      final container = ProviderContainer(
        overrides: [
          databaseProvider.overrideWithValue(db),
          audioEngineProvider.overrideWithValue(FakeAudioEngine()),
        ],
      );
      addTearDown(container.dispose);
      final controller = container.read(mySpaceProvider.notifier);
      final track = _track('a1', 'Artist A');
      final taste = container.read(tasteStoreProvider);

      controller.handleListenSignal(
        track,
        ListenSignal.dislike25,
        spamGuard: true,
      );
      expect(taste.artistWeight('Artist A'), 0);

      controller.handleListenSignal(track, ListenSignal.dislike25);
      expect(taste.artistWeight('Artist A'), -6);

      controller.handleListenSignal(track, ListenSignal.completed75);
      expect(taste.artistWeight('Artist A'), 2);

      controller.handleListenSignal(track, ListenSignal.quickSkip);
      expect(taste.artistWeight('Artist A'), 2);
    },
  );
}
