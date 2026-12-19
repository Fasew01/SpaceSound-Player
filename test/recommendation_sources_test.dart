import 'dart:math' as math;

import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:spacesound/core/db/app_database.dart';
import 'package:spacesound/core/db/library_repository.dart';
import 'package:spacesound/core/providers/db_providers.dart';
import 'package:spacesound/core/storage/settings_repository.dart';
import 'package:spacesound/features/my_space/domain/cold_start.dart';
import 'package:spacesound/features/my_space/presentation/my_space_controller.dart';
import 'package:spacesound/features/my_space/presentation/recommendation_sources.dart';
import 'package:spacesound/features/sources/models/source_track.dart';

import 'fakes.dart';

SourceTrack _chartTrack(int index, {int? plays, bool official = false}) =>
    SourceTrack(
      source: 'youtube',
      id: 'chart_$index',
      title: 'Chart Track $index',
      artist: 'Chart Artist $index',
      duration: const Duration(seconds: 180),
      playCount: plays,
      isOfficial: official,
    );

void main() {
  group('recommendationSourceOrder', () {
    test('YouTube Music is first, then Piped, Deezer and SoundCloud last', () {
      expect(recommendationSourceOrder(SourcePriority.auto), [
        RecommendationSourceKind.youtubeMusic,
        RecommendationSourceKind.piped,
        RecommendationSourceKind.deezer,
        RecommendationSourceKind.soundcloud,
      ]);
      expect(recommendationSourceOrder(SourcePriority.youtubeFirst), [
        RecommendationSourceKind.youtubeMusic,
        RecommendationSourceKind.piped,
        RecommendationSourceKind.deezer,
        RecommendationSourceKind.soundcloud,
      ]);
    });

    test('InnerTube outage cascades Piped -> Deezer -> SoundCloud', () {
      expect(
        recommendationSourceOrder(
          SourcePriority.auto,
          available: {
            RecommendationSourceKind.piped,
            RecommendationSourceKind.deezer,
            RecommendationSourceKind.soundcloud,
          },
        ),
        [
          RecommendationSourceKind.piped,
          RecommendationSourceKind.deezer,
          RecommendationSourceKind.soundcloud,
        ],
      );
      expect(
        recommendationSourceOrder(
          SourcePriority.auto,
          available: {RecommendationSourceKind.soundcloud},
        ),
        [RecommendationSourceKind.soundcloud],
      );
    });

    test('explicit soundcloudOnly choice is respected', () {
      expect(recommendationSourceOrder(SourcePriority.soundcloudOnly), [
        RecommendationSourceKind.soundcloud,
      ]);
    });
  });

  group('pickColdStartSeeds', () {
    test('returns 3-5 popular tracks and drops low-play tracks', () {
      final chart = <SourceTrack>[
        for (var i = 0; i < 12; i++)
          _chartTrack(i, plays: i == 0 ? 500 : 10000 + i, official: i.isEven),
      ];
      final seeds = pickColdStartSeeds(chart, random: math.Random(7));
      expect(seeds.length, inInclusiveRange(3, 5));
      expect(seeds.every((track) => track.id != 'chart_0'), isTrue);
      expect(seeds.every((track) => (track.playCount ?? 0) >= 1000), isTrue);
    });

    test('drops clips under 45 seconds', () {
      final seeds = pickColdStartSeeds([
        const SourceTrack(
          source: 'youtube',
          id: 'short',
          title: 'Clip',
          artist: 'A',
          duration: Duration(seconds: 30),
          playCount: 100000,
        ),
        _chartTrack(1, plays: 5000),
      ], random: math.Random(1));
      expect(seeds.map((track) => track.id), isNot(contains('short')));
    });
  });

  group('smart source selection in the wave controller', () {
    late AppDatabase db;

    setUp(() {
      db = AppDatabase(NativeDatabase.memory());
    });

    tearDown(() async {
      await db.close();
    });

    test(
      'falls back to SoundCloud when YouTube Music returns nothing',
      () async {
        final empty = FakeMusicSource(const []);
        final fallback = FakeMusicSource(const [
          SourceTrack(
            source: 'soundcloud',
            id: 'sc1',
            title: 'Fallback Song',
            artist: 'Someone',
            duration: Duration(seconds: 200),
          ),
        ]);
        final container = ProviderContainer(
          overrides: [
            databaseProvider.overrideWithValue(db),
            recommendationSourcesProvider.overrideWith(
              (ref) async => RecommendationSources([
                RecommendationSourceEntry(
                  kind: RecommendationSourceKind.youtubeMusic,
                  source: empty,
                ),
                RecommendationSourceEntry(
                  kind: RecommendationSourceKind.soundcloud,
                  source: fallback,
                ),
              ]),
            ),
          ],
        );
        addTearDown(container.dispose);

        await container.read(mySpaceProvider.notifier).loadMore();

        expect(container.read(mySpaceProvider).tracks.single.id, 'sc1');
        expect(empty.queries, isNotEmpty);
        expect(fallback.queries, isNotEmpty);
      },
    );

    test(
      'InnerTube outage cascades Piped relatedStreams -> Deezer -> SoundCloud',
      () async {
        final calls = <String>[];
        final soundcloud = FakeMusicSource(const [
          SourceTrack(
            source: 'soundcloud',
            id: 'sc-last',
            title: 'Last Resort',
            artist: 'Someone',
          ),
        ]);
        final container = ProviderContainer(
          overrides: [
            databaseProvider.overrideWithValue(db),
            recommendationSourcesProvider.overrideWith(
              (ref) async => RecommendationSources([
                RecommendationSourceEntry(
                  kind: RecommendationSourceKind.piped,
                  source: FakeMusicSource(const []),
                  relatedLoader: (seed) async {
                    calls.add('piped:$seed');
                    return const [];
                  },
                ),
                RecommendationSourceEntry(
                  kind: RecommendationSourceKind.deezer,
                  source: FakeMusicSource(const []),
                  artistRadioLoader: (artist) async {
                    calls.add('deezer:$artist');
                    return const [
                      SourceTrack(
                        source: 'deezer',
                        id: 'dz1',
                        title: 'Deezer Graph Track',
                        artist: 'Graph Artist',
                        duration: Duration(seconds: 190),
                      ),
                    ];
                  },
                ),
                RecommendationSourceEntry(
                  kind: RecommendationSourceKind.soundcloud,
                  source: soundcloud,
                ),
              ]),
            ),
          ],
        );
        addTearDown(container.dispose);

        final likes = LikesRepository(db);
        await likes.toggle(
          const SourceTrack(
            source: 'youtube',
            id: 'seedVideo',
            title: 'Seed Song',
            artist: 'Seed Artist',
            duration: Duration(seconds: 200),
          ),
        );
        await container.read(mySpaceProvider.notifier).loadMore();

        expect(calls, contains('piped:seedVideo'));
        expect(calls, contains('deezer:Seed Artist'));
        final tracks = container.read(mySpaceProvider).tracks;
        expect(tracks.map((track) => track.id), contains('dz1'));
        // SoundCloud search runs only after Piped and Deezer search returned
        // too little; it is never the primary graph source.
        expect(soundcloud.queries, isNotEmpty);
      },
    );

    test(
      'cold start uses chart tracks as seeds when history is empty',
      () async {
        final source = FakeMusicSource(const []);
        final container = ProviderContainer(
          overrides: [
            databaseProvider.overrideWithValue(db),
            recommendationSourcesProvider.overrideWith(
              (ref) async => RecommendationSources([
                RecommendationSourceEntry(
                  kind: RecommendationSourceKind.youtubeMusic,
                  source: source,
                  chartLoader: () async => [
                    for (var i = 0; i < 8; i++)
                      _chartTrack(i, plays: 200000 + i, official: true),
                  ],
                ),
              ]),
            ),
          ],
        );
        addTearDown(container.dispose);

        await container.read(mySpaceProvider.notifier).loadMore();

        final tracks = container.read(mySpaceProvider).tracks;
        expect(tracks, isNotEmpty);
        expect(tracks.every((track) => track.id.startsWith('chart_')), isTrue);
        expect(
          container.read(mySpaceProvider.notifier).currentQueries,
          anyElement(contains('Chart Artist')),
        );
      },
    );
  });
}
