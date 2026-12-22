import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:spacesound/core/audio/audio_engine.dart';
import 'package:spacesound/core/db/app_database.dart';
import 'package:spacesound/core/db/library_repository.dart';
import 'package:spacesound/core/providers/db_providers.dart';
import 'package:spacesound/core/providers/network_providers.dart';
import 'package:spacesound/core/providers/settings_providers.dart';
import 'package:spacesound/core/storage/settings_repository.dart';
import 'package:spacesound/features/my_space/domain/cold_start.dart';
import 'package:spacesound/features/my_space/presentation/my_space_controller.dart';
import 'package:spacesound/features/my_space/presentation/recommendation_sources.dart';
import 'package:spacesound/features/sources/adaptive_source_scorer.dart';
import 'package:spacesound/features/sources/models/source_track.dart';
import 'package:spacesound/features/sources/music_source.dart';
import 'package:spacesound/features/sources/youtube/youtube_music_source.dart';

import 'package:dio/dio.dart';

import 'fakes.dart';

final class _CountingAdapter implements HttpClientAdapter {
  int calls = 0;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<List<int>>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    calls++;
    return ResponseBody.fromString(
      '{}',
      200,
      headers: {
        Headers.contentTypeHeader: ['application/json'],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

final class _HangingMusicSource implements MusicSource {
  @override
  Future<List<SourceTrack>> searchTracks(
    String query, {
    int limit = 25,
    int offset = 0,
    CancelToken? cancelToken,
  }) => Completer<List<SourceTrack>>().future;

  @override
  Future<Uri> resolveStream(TrackRef ref) => Completer<Uri>().future;
}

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
    test(
      'YouTube Music is first, then Piped, Deezer, RusMp3 and SoundCloud',
      () {
        expect(recommendationSourceOrder(SourcePriority.auto), [
          RecommendationSourceKind.youtubeMusic,
          RecommendationSourceKind.piped,
          RecommendationSourceKind.deezer,
          RecommendationSourceKind.rusmp3,
          RecommendationSourceKind.soundcloud,
        ]);
        expect(recommendationSourceOrder(SourcePriority.youtubeFirst), [
          RecommendationSourceKind.youtubeMusic,
          RecommendationSourceKind.piped,
          RecommendationSourceKind.deezer,
          RecommendationSourceKind.rusmp3,
          RecommendationSourceKind.soundcloud,
        ]);
      },
    );

    test(
      'InnerTube outage cascades Piped -> Deezer -> RusMp3 -> SoundCloud',
      () {
        expect(
          recommendationSourceOrder(
            SourcePriority.auto,
            available: {
              RecommendationSourceKind.piped,
              RecommendationSourceKind.deezer,
              RecommendationSourceKind.rusmp3,
              RecommendationSourceKind.soundcloud,
            },
          ),
          [
            RecommendationSourceKind.piped,
            RecommendationSourceKind.deezer,
            RecommendationSourceKind.rusmp3,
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
        expect(
          recommendationSourceOrder(
            SourcePriority.auto,
            available: {RecommendationSourceKind.rusmp3},
          ),
          [RecommendationSourceKind.rusmp3],
        );
      },
    );

    test('explicit soundcloudOnly choice is respected', () {
      expect(recommendationSourceOrder(SourcePriority.soundcloudOnly), [
        RecommendationSourceKind.soundcloud,
      ]);
    });

    test('fallbacks are ranked by applied filter depth', () {
      expect(
        recommendationSourceDepth(RecommendationSourceKind.youtubeMusic),
        greaterThan(recommendationSourceDepth(RecommendationSourceKind.piped)),
      );
      expect(
        recommendationSourceDepth(RecommendationSourceKind.piped),
        greaterThan(recommendationSourceDepth(RecommendationSourceKind.deezer)),
      );
      expect(
        recommendationSourceDepth(RecommendationSourceKind.deezer),
        greaterThanOrEqualTo(
          recommendationSourceDepth(RecommendationSourceKind.rusmp3),
        ),
      );
      expect(
        recommendationSourceDepth(RecommendationSourceKind.rusmp3),
        greaterThan(
          recommendationSourceDepth(RecommendationSourceKind.soundcloud),
        ),
      );
      // Even if entries are supplied out of order, the cascade sorts them by
      // filter depth with stable tie-breaking.
      expect(
        recommendationSourceOrder(
          SourcePriority.auto,
          available: const {
            RecommendationSourceKind.soundcloud,
            RecommendationSourceKind.deezer,
            RecommendationSourceKind.piped,
          },
        ),
        [
          RecommendationSourceKind.piped,
          RecommendationSourceKind.deezer,
          RecommendationSourceKind.soundcloud,
        ],
      );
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
        // Deezer answered and is pinned for the wave; SoundCloud is never
        // mixed in after a working fallback has been selected.
        expect(soundcloud.queries, isEmpty);
        expect(
          container.read(mySpaceProvider.notifier).activeRecommendationSource,
          RecommendationSourceKind.deezer,
        );
      },
    );

    test(
      'cached unavailable YouTube Music switches instantly to live RusMp3',
      () async {
        SharedPreferences.setMockInitialValues(<String, Object>{});
        final prefs = await SharedPreferences.getInstance();
        final settings = SettingsRepository(prefs: prefs);
        final now = DateTime.now();
        await settings.saveAdaptiveScorer(
          jsonEncode({
            'statuses': {
              for (final kind in <AdaptiveSourceKind>[
                AdaptiveSourceKind.youtubeMusic,
                AdaptiveSourceKind.piped,
                AdaptiveSourceKind.deezer,
                AdaptiveSourceKind.soundcloud,
              ])
                kind.name: {
                  'available': false,
                  'error': 'blocked without VPN',
                  'checkedAt': now.toIso8601String(),
                },
              AdaptiveSourceKind.rusmp3.name: {
                'available': true,
                'latencyMs': 120,
                'checkedAt': now.toIso8601String(),
              },
            },
            'lastChecked': now.toIso8601String(),
          }),
        );

        final youtubeAdapter = _CountingAdapter();
        final youtube = YouTubeMusicSource(
          dio: Dio()..httpClientAdapter = youtubeAdapter,
        );
        final rus = FakeMusicSource([
          for (var i = 0; i < 20; i++)
            SourceTrack(
              source: 'rusmp3',
              id: 'https://hitmotop.com/rf$i.mp3',
              title: 'RF Song $i',
              artist: 'RF Artist $i',
              duration: const Duration(seconds: 200),
            ),
        ]);
        var pipedLoaded = false;
        var soundcloudLoaded = false;
        final container = ProviderContainer(
          overrides: [
            databaseProvider.overrideWithValue(db),
            settingsRepositoryProvider.overrideWithValue(settings),
            youtubeMusicSourceProvider.overrideWithValue(youtube),
            rusMp3SourceProvider.overrideWith((ref) async => rus),
            pipedSourceProvider.overrideWith((ref) async {
              pipedLoaded = true;
              return FakeMusicSource(const []);
            }),
            soundCloudSourceProvider.overrideWith((ref) async {
              soundcloudLoaded = true;
              return FakeMusicSource(const []);
            }),
          ],
        );
        addTearDown(container.dispose);

        final stopwatch = Stopwatch()..start();
        await container.read(mySpaceProvider.notifier).loadMore();
        stopwatch.stop();

        final tracks = container.read(mySpaceProvider).tracks;
        expect(tracks, isNotEmpty);
        expect(tracks.every((track) => track.source == 'rusmp3'), isTrue);
        expect(
          container.read(mySpaceProvider.notifier).activeRecommendationSource,
          RecommendationSourceKind.rusmp3,
        );
        // Cached-unavailable sources are filtered before any network wait.
        expect(youtubeAdapter.calls, 0);
        expect(pipedLoaded, isFalse);
        expect(soundcloudLoaded, isFalse);
        expect(stopwatch.elapsedMilliseconds, lessThan(1000));
      },
    );

    test(
      'cold start skips a slow YouTube Music and uses the fast source',
      () async {
        final deezerTracks = <SourceTrack>[
          for (var i = 0; i < 18; i++)
            SourceTrack(
              source: 'deezer',
              id: 'dz$i',
              title: 'Deezer Song $i',
              artist: 'Deezer Artist $i',
              duration: const Duration(seconds: 200),
              playCount: 500000 + i,
              isOfficial: true,
            ),
        ];
        final deezer = FakeMusicSource(deezerTracks);
        final container = ProviderContainer(
          overrides: [
            databaseProvider.overrideWithValue(db),
            recommendationSourcesProvider.overrideWith(
              (ref) async => RecommendationSources([
                RecommendationSourceEntry(
                  kind: RecommendationSourceKind.youtubeMusic,
                  source: _HangingMusicSource(),
                  chartLoader: () => Completer<List<SourceTrack>>().future,
                ),
                RecommendationSourceEntry(
                  kind: RecommendationSourceKind.deezer,
                  source: deezer,
                  chartLoader: () async => deezerTracks.take(8).toList(),
                ),
              ]),
            ),
          ],
        );
        addTearDown(container.dispose);

        final stopwatch = Stopwatch()..start();
        await container.read(mySpaceProvider.notifier).loadMore();
        stopwatch.stop();

        final tracks = container.read(mySpaceProvider).tracks;
        expect(tracks, isNotEmpty);
        expect(tracks.every((track) => track.source == 'deezer'), isTrue);
        expect(
          container.read(mySpaceProvider.notifier).activeRecommendationSource,
          RecommendationSourceKind.deezer,
        );
        // YouTube Music hangs forever; the deadline must hand over to Deezer.
        expect(stopwatch.elapsedMilliseconds, lessThan(2500));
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
