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
    test('only YouTube Music then Deezer are ever recommendation sources', () {
      for (final priority in SourcePriority.values) {
        expect(recommendationSourceOrder(priority), [
          RecommendationSourceKind.youtubeMusic,
          RecommendationSourceKind.deezer,
        ]);
      }
    });

    test('RusMp3, Piped and SoundCloud are never used even as fallbacks', () {
      expect(
        recommendationSourceOrder(
          SourcePriority.auto,
          available: {
            RecommendationSourceKind.youtubeMusic,
            RecommendationSourceKind.piped,
            RecommendationSourceKind.deezer,
            RecommendationSourceKind.rusmp3,
            RecommendationSourceKind.soundcloud,
          },
        ),
        [
          RecommendationSourceKind.youtubeMusic,
          RecommendationSourceKind.deezer,
        ],
      );
      expect(
        recommendationSourceOrder(
          SourcePriority.auto,
          available: {RecommendationSourceKind.deezer},
        ),
        [RecommendationSourceKind.deezer],
      );
      expect(
        recommendationSourceOrder(
          SourcePriority.auto,
          available: {RecommendationSourceKind.rusmp3},
        ),
        isEmpty,
      );
      expect(
        recommendationSourceOrder(
          SourcePriority.auto,
          available: {
            RecommendationSourceKind.piped,
            RecommendationSourceKind.rusmp3,
            RecommendationSourceKind.soundcloud,
          },
        ),
        isEmpty,
      );
    });

    test('source depth ranks YouTube Music above Deezer only', () {
      expect(
        recommendationSourceDepth(RecommendationSourceKind.youtubeMusic),
        greaterThan(recommendationSourceDepth(RecommendationSourceKind.deezer)),
      );
      expect(
        recommendationSourceDepth(RecommendationSourceKind.deezer),
        greaterThan(
          recommendationSourceDepth(RecommendationSourceKind.soundcloud),
        ),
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

  group('cold start weight', () {
    test('is 1 only with zero signals and 0 from the first signal', () {
      expect(coldStartWeightForSignals(-1), 1.0);
      expect(coldStartWeightForSignals(0), 1.0);
      expect(coldStartWeightForSignals(1), 0.0);
      expect(coldStartWeightForSignals(7), 0.0);
      expect(coldStartWeightForSignals(15), 0.0);
    });

    test('counts likes plus distinct favorite artists', () {
      expect(
        coldStartWeight(
          likesCount: 5,
          favoriteArtists: const ['The Weeknd', ' the weeknd ', 'SZA'],
        ),
        0.0,
      );
      expect(
        coldStartWeight(
          likesCount: 0,
          favoriteArtists: const ['The Weeknd', ' the weeknd ', 'SZA'],
        ),
        0.0,
      );
      expect(
        coldStartWeight(likesCount: 0, favoriteArtists: const [' ', '']),
        1.0,
      );
    });

    test('onboarding pool is locale-aware and shares starter artists', () {
      final ru = onboardingArtists(russian: true);
      final en = onboardingArtists(russian: false);
      final ruCount = ru.where(onboardingArtistsRu.contains).length;
      final enCount = en.where(onboardingArtistsEn.contains).length;
      expect(ruCount, greaterThan(ru.length ~/ 2));
      expect(enCount, greaterThan(en.length ~/ 2));
      for (final artist in ru) {
        expect(
          onboardingArtistsRu.contains(artist) ||
              onboardingArtistsEn.contains(artist),
          isTrue,
        );
      }
    });

    test('cold-start filter drops remixes, filler and tracks over 8 min', () {
      const artist = 'Popular Artist';
      const good = SourceTrack(
        source: 'deezer',
        id: 'ok',
        title: 'Real Hit',
        artist: artist,
        duration: Duration(minutes: 4),
        playCount: 500000,
        isOfficial: true,
      );
      const remix = SourceTrack(
        source: 'deezer',
        id: 'remix',
        title: 'Real Hit (Remix)',
        artist: artist,
        duration: Duration(minutes: 4),
        playCount: 500000,
      );
      const long = SourceTrack(
        source: 'deezer',
        id: 'long',
        title: 'Real Hit',
        artist: artist,
        duration: Duration(minutes: 9),
        playCount: 500000,
      );
      const filler = SourceTrack(
        source: 'deezer',
        id: 'filler',
        title: 'Kevin MacLeod - Ambient Loop',
        artist: 'Kevin MacLeod',
        duration: Duration(minutes: 4),
        playCount: 500000,
      );
      final seeds = pickColdStartSeeds(
        [good, remix, long, filler],
        random: math.Random(1),
        min: 1,
      );
      expect(seeds.map((track) => track.id), ['ok']);
    });

    test('drops cold-start candidates missing from either catalogue', () async {
      const both = SourceTrack(
        source: 'deezer',
        id: 'both',
        title: 'Playable Song',
        artist: 'Artist One',
        duration: Duration(seconds: 200),
      );
      const onlyRus = SourceTrack(
        source: 'deezer',
        id: 'rus',
        title: 'Russian Only',
        artist: 'Artist Two',
        duration: Duration(seconds: 200),
      );
      final verified = await filterVerifiedColdStartTracks(
        const [both, onlyRus],
        searchRusMp3: (query) async =>
            query.contains('Artist Two') ? const [] : const [both],
        searchSoundCloud: (query) async =>
            query.contains('Artist Two') ? const [onlyRus] : const [both],
      );
      expect(verified.map((track) => track.id), ['both']);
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
      'falls back to the Deezer related/top graph when YouTube Music is dry',
      () async {
        final empty = FakeMusicSource(const []);
        final fallback = FakeMusicSource(const []);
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
                  kind: RecommendationSourceKind.deezer,
                  source: fallback,
                  artistRadioLoader: (artist) async {
                    fallback.queries.add('graph:$artist');
                    return const [
                      SourceTrack(
                        source: 'deezer',
                        id: 'dz1',
                        title: 'Fallback Song',
                        artist: 'Someone',
                        duration: Duration(seconds: 200),
                      ),
                    ];
                  },
                ),
              ]),
            ),
          ],
        );
        addTearDown(container.dispose);
        await LikesRepository(db).toggle(
          const SourceTrack(
            source: 'youtube',
            id: 'seedVideo',
            title: 'Seed Song',
            artist: 'Seed Artist',
            duration: Duration(seconds: 200),
          ),
        );

        await container.read(mySpaceProvider.notifier).loadMore();

        expect(container.read(mySpaceProvider).tracks.single.id, 'dz1');
        expect(fallback.queries, isNotEmpty);
      },
    );

    test('YouTube Music outage uses only the Deezer graph, never Piped, RusMp3 '
        'or SoundCloud', () async {
      final graphCalls = <String>[];
      final rus = FakeMusicSource(const [
        SourceTrack(
          source: 'rusmp3',
          id: 'rus1',
          title: 'Open MP3 Fallback',
          artist: 'RF Artist',
        ),
      ]);
      final soundcloud = FakeMusicSource(const [
        SourceTrack(
          source: 'soundcloud',
          id: 'sc1',
          title: 'SoundCloud Fallback',
          artist: 'SC Artist',
        ),
      ]);
      final piped = FakeMusicSource(const [
        SourceTrack(
          source: 'piped',
          id: 'piped1',
          title: 'Piped Fallback',
          artist: 'Piped Artist',
        ),
      ]);
      final container = ProviderContainer(
        overrides: [
          databaseProvider.overrideWithValue(db),
          recommendationSourcesProvider.overrideWith(
            (ref) async => RecommendationSources([
              RecommendationSourceEntry(
                kind: RecommendationSourceKind.youtubeMusic,
                source: FakeMusicSource(const []),
              ),
              RecommendationSourceEntry(
                kind: RecommendationSourceKind.piped,
                source: piped,
              ),
              RecommendationSourceEntry(
                kind: RecommendationSourceKind.deezer,
                source: FakeMusicSource(const []),
                artistRadioLoader: (artist) async {
                  graphCalls.add(artist);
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
                kind: RecommendationSourceKind.rusmp3,
                source: rus,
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

      expect(graphCalls, contains('Seed Artist'));
      final tracks = container.read(mySpaceProvider).tracks;
      expect(tracks.map((track) => track.id), contains('dz1'));
      expect(tracks.every((track) => track.source == 'deezer'), isTrue);
      expect(rus.queries, isEmpty);
      expect(soundcloud.queries, isEmpty);
      expect(piped.queries, isEmpty);
      expect(
        container.read(mySpaceProvider.notifier).activeRecommendationSource,
        RecommendationSourceKind.deezer,
      );
    });

    test(
      'RusMp3 is never used as a recommendation fallback even if listed',
      () async {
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
        final container = ProviderContainer(
          overrides: [
            databaseProvider.overrideWithValue(db),
            recommendationSourcesProvider.overrideWith(
              (ref) async => RecommendationSources([
                RecommendationSourceEntry(
                  kind: RecommendationSourceKind.youtubeMusic,
                  source: FakeMusicSource(const []),
                ),
                RecommendationSourceEntry(
                  kind: RecommendationSourceKind.rusmp3,
                  source: rus,
                ),
              ]),
            ),
          ],
        );
        addTearDown(container.dispose);

        await container.read(mySpaceProvider.notifier).loadMore();

        expect(container.read(mySpaceProvider).tracks, isEmpty);
        expect(rus.queries, isEmpty);
        expect(
          container.read(mySpaceProvider.notifier).activeRecommendationSource,
          isNot(RecommendationSourceKind.rusmp3),
        );
      },
    );

    test('cached unavailable YouTube Music switches instantly to Deezer only, '
        'never RusMp3 or SoundCloud', () async {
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
            ])
              kind.name: {
                'available': false,
                'error': 'blocked without VPN',
                'checkedAt': now.toIso8601String(),
              },
            for (final kind in <AdaptiveSourceKind>[
              AdaptiveSourceKind.deezer,
              AdaptiveSourceKind.rusmp3,
              AdaptiveSourceKind.soundcloud,
            ])
              kind.name: {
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
      final sources = await container.read(
        recommendationSourcesProvider.future,
      );
      stopwatch.stop();

      expect(sources.entries.map((entry) => entry.kind), [
        RecommendationSourceKind.deezer,
      ]);
      // Cached-unavailable YouTube Music is filtered before any network
      // wait; RusMp3 is never selected even though its cache is live.
      expect(youtubeAdapter.calls, 0);
      expect(rus.queries, isEmpty);
      expect(pipedLoaded, isFalse);
      expect(soundcloudLoaded, isFalse);
      expect(stopwatch.elapsedMilliseconds, lessThan(1000));
    });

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
        final probe = FakeMusicSource(deezerTracks);
        final container = ProviderContainer(
          overrides: [
            databaseProvider.overrideWithValue(db),
            rusMp3SourceProvider.overrideWith((ref) async => probe),
            soundCloudSourceProvider.overrideWith((ref) async => probe),
            recommendationSourcesProvider.overrideWith(
              (ref) async => RecommendationSources([
                RecommendationSourceEntry(
                  kind: RecommendationSourceKind.youtubeMusic,
                  source: _HangingMusicSource(),
                ),
                RecommendationSourceEntry(
                  kind: RecommendationSourceKind.deezer,
                  source: deezer,
                  artistTopLoader: (artist) async => deezerTracks,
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
        // YouTube Music hangs forever; the verified Deezer pool must not wait
        // for its timeout.
        expect(stopwatch.elapsedMilliseconds, lessThan(2500));
      },
    );

    test(
      'zero-signal cold start builds seeds from locale onboarding top-3',
      () async {
        final loadedArtists = <String>[];
        SourceTrack track(String artist, int index) => SourceTrack(
          source: 'deezer',
          id: '${artist}_$index',
          title: 'Hit $index',
          artist: artist,
          duration: const Duration(seconds: 180),
          playCount: 500000 + index,
          isOfficial: true,
        );
        final container = ProviderContainer(
          overrides: [
            databaseProvider.overrideWithValue(db),
            recommendationSourcesProvider.overrideWith(
              (ref) async => RecommendationSources([
                RecommendationSourceEntry(
                  kind: RecommendationSourceKind.youtubeMusic,
                  source: FakeMusicSource(const []),
                ),
                RecommendationSourceEntry(
                  kind: RecommendationSourceKind.deezer,
                  source: FakeMusicSource(const []),
                  artistTopLoader: (artist) async {
                    loadedArtists.add(artist);
                    return [for (var i = 0; i < 3; i++) track(artist, i)];
                  },
                ),
              ]),
            ),
          ],
        );
        addTearDown(container.dispose);

        await container.read(mySpaceProvider.notifier).loadMore();

        final tracks = container.read(mySpaceProvider).tracks;
        expect(tracks, isNotEmpty);
        expect(tracks.every((track) => track.source == 'deezer'), isTrue);
        final pool = onboardingArtists(russian: false);
        expect(loadedArtists.toSet(), pool.toSet());
        expect(
          container.read(mySpaceProvider.notifier).currentQueries,
          isNotEmpty,
        );
      },
    );

    test(
      'profile with a like or favorite artist skips cold start and uses graph',
      () async {
        final topCalls = <String>[];
        final graphCalls = <String>[];
        final container = ProviderContainer(
          overrides: [
            databaseProvider.overrideWithValue(db),
            recommendationSourcesProvider.overrideWith(
              (ref) async => RecommendationSources([
                RecommendationSourceEntry(
                  kind: RecommendationSourceKind.youtubeMusic,
                  source: FakeMusicSource(const []),
                ),
                RecommendationSourceEntry(
                  kind: RecommendationSourceKind.deezer,
                  source: FakeMusicSource(const []),
                  artistTopLoader: (artist) async {
                    topCalls.add(artist);
                    return [
                      SourceTrack(
                        source: 'deezer',
                        id: 'top_$artist',
                        title: 'Cold Start Track',
                        artist: artist,
                        duration: const Duration(seconds: 180),
                      ),
                    ];
                  },
                  artistRadioLoader: (artist) async {
                    graphCalls.add(artist);
                    return [
                      SourceTrack(
                        source: 'deezer',
                        id: 'graph_$artist',
                        title: 'Graph Track',
                        artist: artist,
                        duration: const Duration(seconds: 180),
                      ),
                    ];
                  },
                ),
              ]),
            ),
          ],
        );
        addTearDown(container.dispose);
        await LikesRepository(db).toggle(
          const SourceTrack(
            source: 'youtube',
            id: 'liked',
            title: 'Liked Song',
            artist: 'Liked Artist',
            duration: Duration(seconds: 200),
          ),
        );

        await container.read(mySpaceProvider.notifier).loadMore();

        expect(topCalls, isEmpty);
        expect(graphCalls, contains('Liked Artist'));
        final tracks = container.read(mySpaceProvider).tracks;
        expect(tracks, isNotEmpty);
        expect(tracks.every((track) => track.id.startsWith('graph_')), isTrue);
      },
    );

    test('zero-signal cold start follows the Russian app locale', () async {
      SharedPreferences.setMockInitialValues(<String, Object>{
        'settings.language': 'ru',
      });
      final prefs = await SharedPreferences.getInstance();
      final settings = SettingsRepository(prefs: prefs);
      final loadedArtists = <String>[];
      final container = ProviderContainer(
        overrides: [
          databaseProvider.overrideWithValue(db),
          settingsRepositoryProvider.overrideWithValue(settings),
          recommendationSourcesProvider.overrideWith(
            (ref) async => RecommendationSources([
              RecommendationSourceEntry(
                kind: RecommendationSourceKind.youtubeMusic,
                source: FakeMusicSource(const []),
              ),
              RecommendationSourceEntry(
                kind: RecommendationSourceKind.deezer,
                source: FakeMusicSource(const []),
                artistTopLoader: (artist) async {
                  loadedArtists.add(artist);
                  return [
                    SourceTrack(
                      source: 'deezer',
                      id: 'ru_$artist',
                      title: 'Популярный хит',
                      artist: artist,
                      duration: const Duration(seconds: 190),
                      playCount: 500000,
                      isOfficial: true,
                    ),
                  ];
                },
              ),
            ]),
          ),
        ],
      );
      addTearDown(container.dispose);

      await container.read(mySpaceProvider.notifier).loadMore();

      final expected = onboardingArtists(russian: true);
      expect(loadedArtists.toSet(), expected.toSet());
      expect(
        loadedArtists.where(onboardingArtistsRu.contains).length,
        greaterThan(loadedArtists.where(onboardingArtistsEn.contains).length),
      );
      final tracks = container.read(mySpaceProvider).tracks;
      expect(tracks, isNotEmpty);
      expect(tracks.every((track) => track.source == 'deezer'), isTrue);
    });
  });
}
