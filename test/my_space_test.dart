import 'package:dio/dio.dart';
import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:spacesound/core/db/app_database.dart';
import 'package:spacesound/core/db/library_repository.dart';
import 'package:spacesound/core/providers/db_providers.dart';
import 'package:spacesound/core/audio/audio_engine.dart';
import 'package:spacesound/core/providers/audio_providers.dart';
import 'package:spacesound/core/providers/network_providers.dart';
import 'package:spacesound/features/my_space/domain/match_score.dart';
import 'package:spacesound/features/my_space/presentation/my_space_controller.dart';
import 'package:spacesound/features/my_space/presentation/recommendation_sources.dart';
import 'package:spacesound/features/player/playback_controller.dart';
import 'package:spacesound/features/sources/music_source.dart';
import 'package:spacesound/features/sources/models/source_track.dart';

import 'fakes.dart';

const _full = SourceTrack(
  source: 'soundcloud',
  id: '1',
  title: 'Chill Piano',
  artist: 'Daft Punk',
  duration: Duration(seconds: 210),
);
const _duplicate = SourceTrack(
  source: 'soundcloud',
  id: '2',
  title: 'chill piano (Remix)',
  artist: 'daft punk',
  duration: Duration(seconds: 215),
);
const _preview = SourceTrack(
  source: 'soundcloud',
  id: '3',
  title: 'Chill Piano Clip',
  artist: 'Daft Punk',
  duration: Duration(seconds: 30),
  isPreview: true,
);
const _short = SourceTrack(
  source: 'soundcloud',
  id: '4',
  title: 'Teaser',
  artist: 'Daft Punk',
  duration: Duration(seconds: 40),
);

void main() {
  late AppDatabase db;
  late FakeMusicSource source;
  late ProviderContainer container;

  setUp(() {
    db = AppDatabase(NativeDatabase.memory());
    source = FakeMusicSource(const [_full, _duplicate, _preview, _short]);
    container = ProviderContainer(
      overrides: [
        databaseProvider.overrideWithValue(db),
        soundCloudSourceProvider.overrideWith((ref) async => source),
        recommendationSourcesProvider.overrideWith(
          (ref) async => RecommendationSources([
            RecommendationSourceEntry(
              kind: RecommendationSourceKind.soundcloud,
              source: source,
            ),
          ]),
        ),
      ],
    );
  });

  tearDown(() async {
    container.dispose();
    await db.close();
  });

  test('keeps full tracks, drops previews, shorts and duplicates', () async {
    final controller = container.read(mySpaceProvider.notifier);
    await controller.loadMore();

    final tracks = container.read(mySpaceProvider).tracks;
    expect(tracks, hasLength(1));
    expect(tracks.single.id, '1');
  });

  test('uses liked artist names as search seeds', () async {
    await LikesRepository(db).toggle(
      const SourceTrack(
        source: 'soundcloud',
        id: '99',
        title: 'X',
        artist: 'Daft Punk',
      ),
    );
    final controller = container.read(mySpaceProvider.notifier);
    await controller.loadMore();

    expect(
      container.read(mySpaceProvider.notifier).currentQueries,
      anyElement(startsWith('Daft Punk')),
    );
  });

  test('mood switch asks for new music with the mood words', () async {
    final controller = container.read(mySpaceProvider.notifier);
    await controller.loadMore();
    await controller.setMood(Mood.energy);

    expect(
      container.read(mySpaceProvider.notifier).currentQueries,
      anyElement(contains('dance')),
    );
    expect(container.read(mySpaceProvider).mood, Mood.energy);
  });

  test('default mood is neutral and never asks for chill piano', () async {
    final controller = container.read(mySpaceProvider.notifier);
    expect(container.read(mySpaceProvider).mood, Mood.any);

    await controller.loadMore();

    final queries = controller.currentQueries;
    expect(queries, isNotEmpty);
    for (final query in queries) {
      final lower = query.toLowerCase();
      expect(lower, isNot(contains('chill')));
      expect(lower, isNot(contains('piano')));
      expect(lower, isNot(contains('ambient')));
      expect(lower, isNot(contains('lo-fi')));
      expect(lower, isNot(contains('lofi')));
    }
  });

  test('balance builds at least 60% of queries from liked tracks', () async {
    await LikesRepository(db).toggle(
      const SourceTrack(
        source: 'soundcloud',
        id: '99',
        title: 'Get Lucky',
        artist: 'Daft Punk',
        duration: Duration(seconds: 200),
      ),
    );
    final controller = container.read(mySpaceProvider.notifier);
    await controller.loadMore();

    final queries = controller.currentQueries;
    final taste = queries
        .where(
          (query) =>
              query.toLowerCase().contains('daft punk') ||
              query.toLowerCase().contains('get lucky'),
        )
        .length;
    expect(taste / queries.length, greaterThanOrEqualTo(0.6));
    expect(
      queries.any(
        (query) =>
            query.contains('piano') ||
            query.contains('chill') ||
            query.contains('ambient'),
      ),
      isFalse,
    );
  });

  test(
    'russian filter keeps Latin-named tracks from Russian queries',
    () async {
      final ruSource = FakeMusicSource(const [
        SourceTrack(
          source: 'youtube',
          id: 'ru1',
          title: 'Breathe',
          artist: 'Pharaoh',
          duration: Duration(seconds: 180),
        ),
      ]);
      final localContainer = ProviderContainer(
        overrides: [
          databaseProvider.overrideWithValue(db),
          audioEngineProvider.overrideWithValue(FakeAudioEngine()),
          recommendationSourcesProvider.overrideWith(
            (ref) async => RecommendationSources([
              RecommendationSourceEntry(
                kind: RecommendationSourceKind.youtubeMusic,
                source: ruSource,
              ),
            ]),
          ),
        ],
      );
      addTearDown(localContainer.dispose);

      await localContainer
          .read(mySpaceProvider.notifier)
          .setFilters(language: LanguageFilter.ru);

      expect(
        localContainer.read(mySpaceProvider).tracks.map((track) => track.id),
        contains('ru1'),
      );
    },
  );

  test('changing a filter auto-plays the first new track', () async {
    final audioEngine = FakeAudioEngine();
    final localContainer = ProviderContainer(
      overrides: [
        databaseProvider.overrideWithValue(db),
        audioEngineProvider.overrideWithValue(audioEngine),
        recommendationSourcesProvider.overrideWith(
          (ref) async => RecommendationSources([
            RecommendationSourceEntry(
              kind: RecommendationSourceKind.youtubeMusic,
              source: InfiniteFakeMusicSource(),
            ),
          ]),
        ),
      ],
    );
    addTearDown(localContainer.dispose);

    await localContainer
        .read(mySpaceProvider.notifier)
        .setFilters(mood: Mood.energy);

    final playback = localContainer.read(playbackProvider);
    expect(playback.current, isNotNull);
    expect(playback.playing, isTrue);
  });

  test('wave auto-loads when next is pressed repeatedly', () async {
    final audioEngine = FakeAudioEngine();
    final source = InfiniteFakeMusicSource();
    final localContainer = ProviderContainer(
      overrides: [
        databaseProvider.overrideWithValue(db),
        soundCloudSourceProvider.overrideWith((ref) async => source),
        audioEngineProvider.overrideWithValue(audioEngine),
        recommendationSourcesProvider.overrideWith(
          (ref) async => RecommendationSources([
            RecommendationSourceEntry(
              kind: RecommendationSourceKind.soundcloud,
              source: source,
            ),
          ]),
        ),
      ],
    );
    addTearDown(() async {
      localContainer.dispose();
    });
    final controller = localContainer.read(mySpaceProvider.notifier);
    await controller.loadMore();
    final playback = localContainer.read(playbackProvider.notifier);
    await playback.playAll(
      localContainer.read(mySpaceProvider).tracks,
      index: 0,
      wave: true,
    );
    for (var i = 0; i < 15; i++) {
      await playback.next();
    }
    final state = localContainer.read(playbackProvider);
    expect(state.current, isNotNull);
    expect(state.queue.length, greaterThan(15));
  });
}

final class InfiniteFakeMusicSource implements MusicSource {
  int _counter = 0;

  @override
  Future<List<SourceTrack>> searchTracks(
    String query, {
    int limit = 25,
    int offset = 0,
    CancelToken? cancelToken,
  }) async {
    final result = <SourceTrack>[];
    for (var i = 0; i < 12; i++) {
      final n = _counter++;
      result.add(
        SourceTrack(
          source: 'soundcloud',
          id: 'inf_$n',
          title: 'Infinite Track $n',
          artist: 'Artist ${n % 5}',
          duration: const Duration(seconds: 120),
        ),
      );
    }
    return result;
  }

  @override
  Future<Uri> resolveStream(TrackRef ref) async =>
      Uri.parse('http://127.0.0.1:1/stream.m3u8');
}
