import 'dart:async';

import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:spacesound/core/audio/audio_engine.dart';
import 'package:spacesound/core/db/app_database.dart';
import 'package:spacesound/core/db/library_repository.dart';
import 'package:spacesound/core/providers/audio_providers.dart';
import 'package:spacesound/core/providers/db_providers.dart';
import 'package:spacesound/features/player/playback_controller.dart';
import 'package:spacesound/features/sources/models/source_track.dart';

import 'fakes.dart';

const _tracks = [
  SourceTrack(source: 'soundcloud', id: '1', title: 'First', artist: 'A'),
  SourceTrack(source: 'soundcloud', id: '2', title: 'Second', artist: 'B'),
];

void main() {
  late FakeAudioEngine engine;
  late AppDatabase db;
  late ProviderContainer container;

  setUp(() {
    engine = FakeAudioEngine();
    db = AppDatabase(NativeDatabase.memory());
    container = ProviderContainer(
      overrides: [
        audioEngineProvider.overrideWithValue(engine),
        databaseProvider.overrideWithValue(db),
      ],
    );
  });

  tearDown(() async {
    container.dispose();
    await db.close();
  });

  test('plays a track, records history and saves the queue', () async {
    final controller = container.read(playbackProvider.notifier);

    await controller.playAll(_tracks);

    final state = container.read(playbackProvider);
    expect(state.current?.title, 'First');
    expect(engine.loaded.single.sourceId, '1');
    expect((await HistoryRepository(db).recent()).single.title, 'First');
    expect((await QueueRepository(db).load()), hasLength(2));
  });

  test('like toggle updates state and database', () async {
    final controller = container.read(playbackProvider.notifier);
    await controller.playAll(_tracks);

    await controller.toggleLike();
    expect(container.read(playbackProvider).liked, isTrue);
    expect(await LikesRepository(db).isLiked(_tracks.first.ref), isTrue);

    await controller.toggleLike();
    expect(container.read(playbackProvider).liked, isFalse);
    expect(await LikesRepository(db).all(), isEmpty);
  });

  test('next and previous move through the queue', () async {
    final controller = container.read(playbackProvider.notifier);
    await controller.playAll(_tracks);

    await controller.next();
    expect(container.read(playbackProvider).current?.title, 'Second');
    expect(engine.loaded.last.sourceId, '2');

    await controller.previous();
    expect(container.read(playbackProvider).current?.title, 'First');
  });

  test('enqueue appends to the queue and saves it', () async {
    final controller = container.read(playbackProvider.notifier);

    await controller.playAll([_tracks.first]);

    await controller.enqueue(_tracks.last);

    expect(container.read(playbackProvider).queue, hasLength(2));
    expect(await QueueRepository(db).load(), hasLength(2));
  });

  test('pause updates playback state', () async {
    final controller = container.read(playbackProvider.notifier);

    await controller.playAll(_tracks);
    expect(container.read(playbackProvider).playing, isTrue);

    await controller.pause();
    expect(container.read(playbackProvider).playing, isFalse);
  });

  test('switching tracks loads the next track without overlap', () async {
    final controller = container.read(playbackProvider.notifier);

    await controller.playAll(_tracks);
    await controller.next();

    expect(container.read(playbackProvider).current?.title, 'Second');
    expect(engine.loaded, hasLength(2));
    expect(engine.loaded.last.sourceId, '2');
  });

  test('skips a track with a dead stream and starts the next one', () async {
    engine.failLoadIds.add('1');
    final controller = container.read(playbackProvider.notifier);

    await controller.playAll(_tracks);

    final state = container.read(playbackProvider);
    expect(state.current?.title, 'Second');
    expect(state.playing, isTrue);
    expect(engine.loaded.single.sourceId, '2');
    // The failed track stays in the queue so lists never blink or shrink.
    expect(state.queue.map((track) => track.id), ['1', '2']);
    expect(state.index, 1);
  });

  test('keeps the last track in the queue when its stream fails', () async {
    engine.failLoadIds.add('2');
    final controller = container.read(playbackProvider.notifier);

    await controller.playAll([_tracks.last]);

    final state = container.read(playbackProvider);
    expect(state.queue.map((track) => track.id), ['2']);
    expect(state.current?.id, '2');
    expect(state.playing, isFalse);
  });

  test('prefetches the next queue track in the background', () async {
    final prefetched = <TrackRef>[];
    final gate = Completer<void>();
    final local = ProviderContainer(
      overrides: [
        audioEngineProvider.overrideWithValue(engine),
        databaseProvider.overrideWithValue(db),
        streamPrefetcherProvider.overrideWith(
          (ref) => (track) async {
            prefetched.add(track);
            await gate.future;
            return true;
          },
        ),
      ],
    );
    addTearDown(local.dispose);

    final controller = local.read(playbackProvider.notifier);
    await controller.playAll(_tracks);
    // Background prefetch only starts once the current track is really
    // playing (position >= 500 ms), never during the startup resolution.
    expect(prefetched, isEmpty);
    engine.position.add(const Duration(milliseconds: 500));
    await Future<void>.delayed(Duration.zero);

    // The prefetch starts after the current track is playing and does not
    // block playback or the next switch.
    expect(prefetched.single.sourceId, '2');
    await controller.next();
    expect(local.read(playbackProvider).current?.id, '2');

    gate.complete();
    await Future<void>.delayed(Duration.zero);
  });

  test('prefetches only the next two queue tracks after 500 ms', () async {
    final prefetched = <TrackRef>[];
    final gate = Completer<bool>();
    final tracks = [
      ..._tracks,
      for (var i = 3; i <= 7; i++)
        SourceTrack(
          source: 'soundcloud',
          id: '$i',
          title: 'Track $i',
          artist: 'C',
        ),
    ];
    final local = ProviderContainer(
      overrides: [
        audioEngineProvider.overrideWithValue(engine),
        databaseProvider.overrideWithValue(db),
        streamPrefetcherProvider.overrideWith(
          (ref) => (track) async {
            prefetched.add(track);
            return gate.future;
          },
        ),
      ],
    );
    addTearDown(local.dispose);

    final controller = local.read(playbackProvider.notifier);
    await controller.playAll(tracks);
    engine.position.add(const Duration(milliseconds: 400));
    await Future<void>.delayed(Duration.zero);
    expect(prefetched, isEmpty);
    engine.position.add(const Duration(milliseconds: 500));
    await Future<void>.delayed(Duration.zero);

    // Sequential capped background prefetch: only next[1] and next[2].
    expect(prefetched.map((ref) => ref.sourceId), ['2', '3']);
    expect(local.read(playbackProvider).current?.id, '1');
    gate.complete(true);
    await Future<void>.delayed(Duration.zero);
    // Nothing was removed: the queue is unchanged.
    expect(local.read(playbackProvider).queue.map((track) => track.id), [
      '1',
      '2',
      '3',
      '4',
      '5',
      '6',
      '7',
    ]);
  });

  test('silently removes an unavailable future track from the queue', () async {
    final attempts = <String>[];
    final tracks = [
      ..._tracks,
      const SourceTrack(
        source: 'soundcloud',
        id: '3',
        title: 'Third',
        artist: 'C',
      ),
      const SourceTrack(
        source: 'soundcloud',
        id: '4',
        title: 'Fourth',
        artist: 'D',
      ),
      const SourceTrack(
        source: 'soundcloud',
        id: '5',
        title: 'Fifth',
        artist: 'E',
      ),
    ];
    final local = ProviderContainer(
      overrides: [
        audioEngineProvider.overrideWithValue(engine),
        databaseProvider.overrideWithValue(db),
        streamPrefetcherProvider.overrideWith(
          (ref) => (track) async {
            attempts.add(track.sourceId);
            return track.sourceId != '2';
          },
        ),
      ],
    );
    addTearDown(local.dispose);

    final controller = local.read(playbackProvider.notifier);
    await controller.playAll(tracks);
    engine.position.add(const Duration(milliseconds: 600));
    await Future<void>.delayed(const Duration(milliseconds: 30));

    final state = local.read(playbackProvider);
    // Current playback is untouched; the dead future track disappeared.
    expect(state.current?.id, '1');
    expect(state.playing, isTrue);
    expect(state.queue.map((track) => track.id), ['1', '3', '4', '5']);
    expect(state.index, 0);
    // The shifted tail was warmed again.
    expect(attempts, containsAll(['2', '3', '4']));

    // The persisted queue is updated too.
    final saved = await QueueRepository(db).load();
    expect(saved.map((item) => item.sourceId), ['1', '3', '4', '5']);
  });

  test(
    'validates every future prefetch and removes several broken tracks',
    () async {
      final attempts = <String>[];
      final tracks = [
        ..._tracks,
        for (var i = 3; i <= 6; i++)
          SourceTrack(
            source: 'soundcloud',
            id: '$i',
            title: 'Track $i',
            artist: 'C',
          ),
      ];
      final local = ProviderContainer(
        overrides: [
          audioEngineProvider.overrideWithValue(engine),
          databaseProvider.overrideWithValue(db),
          streamPrefetcherProvider.overrideWith(
            (ref) => (track) async {
              attempts.add(track.sourceId);
              return track.sourceId != '3' && track.sourceId != '4';
            },
          ),
        ],
      );
      addTearDown(local.dispose);

      await local.read(playbackProvider.notifier).playAll(tracks);
      engine.position.add(const Duration(milliseconds: 600));
      await Future<void>.delayed(const Duration(milliseconds: 30));

      final state = local.read(playbackProvider);
      expect(state.current?.id, '1');
      // Track 4 shifted to index 2 after track 3 was removed; its stale
      // prefetch result must still be matched by identity and removed too.
      expect(state.queue.map((track) => track.id), ['1', '2', '5', '6']);
      expect(state.index, 0);
      final saved = await QueueRepository(db).load();
      expect(saved.map((item) => item.sourceId), ['1', '2', '5', '6']);
    },
  );

  test('removing an unavailable upcoming track while playing keeps the current '
      'index and never reloads or advances', () async {
    final attempts = <String>[];
    final tracks = [
      for (var i = 1; i <= 5; i++)
        SourceTrack(
          source: 'soundcloud',
          id: '$i',
          title: 'Track $i',
          artist: 'Artist $i',
          duration: const Duration(seconds: 200),
        ),
    ];
    final local = ProviderContainer(
      overrides: [
        audioEngineProvider.overrideWithValue(engine),
        databaseProvider.overrideWithValue(db),
        streamPrefetcherProvider.overrideWith(
          (ref) => (track) async {
            attempts.add(track.sourceId);
            return track.sourceId != '4';
          },
        ),
      ],
    );
    addTearDown(local.dispose);

    final controller = local.read(playbackProvider.notifier);
    // Start on track 3 so the removed future track (4) shifts the tail
    // right after the current index.
    await controller.playAll(tracks, index: 2);
    engine.position.add(const Duration(milliseconds: 900));
    await Future<void>.delayed(const Duration(milliseconds: 50));

    final state = local.read(playbackProvider);
    expect(state.current?.id, '3');
    expect(state.index, 2);
    expect(state.queue.map((track) => track.id), ['1', '2', '3', '5']);
    expect(state.playing, isTrue);
    expect(state.pending, isFalse);
    expect(state.connectionLost, isFalse);
    // Only the initial load of track 3 happened: no reload and no false
    // transition to track 5.
    expect(engine.loaded.map((ref) => ref.sourceId), ['3']);
    expect(attempts, containsAll(['4', '5']));
  });

  test('a stale load cannot overwrite a newer skipped track', () async {
    final gate = Completer<void>();
    engine.loadGates['1'] = gate;
    final controller = container.read(playbackProvider.notifier);

    final slowFirst = controller.playAll([_tracks.first]);
    await Future<void>.delayed(Duration.zero);
    final fastSecond = controller.playAll([_tracks.last]);
    await fastSecond;
    expect(container.read(playbackProvider).current?.id, '2');

    gate.complete();
    await slowFirst;

    final state = container.read(playbackProvider);
    expect(state.current?.id, '2');
    expect(state.playing, isTrue);
    final history = await HistoryRepository(db).recent();
    expect(history.map((entry) => entry.title), ['Second']);
  });

  test('a failed first load is retried immediately without skipping', () async {
    engine.failOnceLoadIds.add('1');
    final controller = container.read(playbackProvider.notifier);

    await controller.playAll(_tracks);

    final state = container.read(playbackProvider);
    expect(state.current?.id, '1');
    expect(state.playing, isTrue);
    expect(
      engine.loadAttempts.where((ref) => ref.sourceId == '1'),
      hasLength(2),
    );
    expect(engine.loaded.single.sourceId, '1');
  });

  test('shutdown disposes the audio engine', () async {
    final controller = container.read(playbackProvider.notifier);

    await controller.playAll(_tracks);
    await controller.shutdown();

    expect(engine.disposed, isTrue);
    expect(container.read(playbackProvider).current, isNull);
  });
}
