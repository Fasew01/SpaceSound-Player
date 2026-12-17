import 'dart:async';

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
import 'package:spacesound/core/providers/settings_providers.dart';
import 'package:spacesound/core/storage/settings_repository.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:spacesound/features/my_space/domain/match_score.dart';
import 'package:spacesound/features/my_space/domain/track_fingerprint.dart';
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
  group('artist diversity and RU startup', () {
    Future<ProviderContainer> containerFor(
      MusicSource source, {
      Map<String, Object> prefs = const <String, Object>{},
    }) async {
      TestWidgetsFlutterBinding.ensureInitialized();
      SharedPreferences.setMockInitialValues({
        'settings.onboardingDone': true,
        ...prefs,
      });
      final preferences = await SharedPreferences.getInstance();
      final container = ProviderContainer(
        overrides: [
          databaseProvider.overrideWithValue(db),
          audioEngineProvider.overrideWithValue(FakeAudioEngine()),
          settingsRepositoryProvider.overrideWithValue(
            SettingsRepository(prefs: preferences),
          ),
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
      addTearDown(container.dispose);
      return container;
    }

    test('one liked artist cannot flood the wave', () async {
      final catalog = <SourceTrack>[
        for (var i = 0; i < 15; i++)
          SourceTrack(
            source: 'soundcloud',
            id: 'dp$i',
            title: 'DP Song $i',
            artist: 'Daft Punk',
            duration: const Duration(seconds: 200),
            playCount: 5000000,
          ),
        for (var i = 0; i < 25; i++)
          SourceTrack(
            source: 'soundcloud',
            id: 'other$i',
            title: 'Other Song $i',
            artist: 'Artist $i',
            duration: const Duration(seconds: 190),
            playCount: 500000,
          ),
      ];
      await LikesRepository(db).toggle(
        const SourceTrack(
          source: 'soundcloud',
          id: 'liked',
          title: 'Get Lucky',
          artist: 'Daft Punk',
        ),
      );
      final source = _CatalogSource(catalog);
      final local = await containerFor(
        source,
        prefs: {'settings.language': 'en'},
      );
      final controller = local.read(mySpaceProvider.notifier);

      await controller.loadMore();

      final tracks = local.read(mySpaceProvider).tracks;
      expect(tracks.length, greaterThanOrEqualTo(8));
      // No two tracks of one artist in a row.
      for (var i = 1; i < tracks.length; i++) {
        expect(
          normalizeText(tracks[i].artist),
          isNot(normalizeText(tracks[i - 1].artist)),
        );
      }
      // Any 5 consecutive tracks have distinct artists.
      for (var i = 0; i + 5 <= tracks.length; i++) {
        final artists = tracks
            .sublist(i, i + 5)
            .map((track) => normalizeText(track.artist))
            .toSet();
        expect(artists.length, 5);
      }
      final likedCount = tracks
          .where((track) => normalizeText(track.artist) == 'daft punk')
          .length;
      expect(likedCount, lessThanOrEqualTo(3));
    });

    test('Russian UI starts the wave with mostly Russian tracks', () async {
      final source = _LocaleAwareSource();
      final local = await containerFor(
        source,
        prefs: {'settings.language': 'ru'},
      );
      final controller = local.read(mySpaceProvider.notifier);

      await controller.loadMore();

      final tracks = local.read(mySpaceProvider).tracks;
      expect(tracks.length, greaterThanOrEqualTo(10));
      final start = tracks.take(12).toList();
      final russian = start.where((track) => isRussianTrack(track)).length;
      final share = russian / start.length;
      expect(share, greaterThanOrEqualTo(0.6));
      expect(share, lessThanOrEqualTo(0.85));
      expect(source.queries.first, contains(RegExp('[а-яА-ЯёЁ]')));
    });

    test('strict diversity keeps any 6 consecutive tracks distinct', () async {
      final catalog = <SourceTrack>[
        for (var i = 0; i < 15; i++)
          SourceTrack(
            source: 'soundcloud',
            id: 'rep$i',
            title: 'Repeat Song $i',
            artist: 'Repeat Artist',
            duration: const Duration(seconds: 200),
            playCount: 500000,
          ),
        for (var i = 0; i < 20; i++)
          SourceTrack(
            source: 'soundcloud',
            id: 'other$i',
            title: 'Other Song $i',
            artist: 'Other Artist $i',
            duration: const Duration(seconds: 190),
            playCount: 500000,
          ),
      ];
      final local = await containerFor(
        _CatalogSource(catalog),
        prefs: {'settings.language': 'en'},
      );
      final controller = local.read(mySpaceProvider.notifier);

      await controller.loadMore();

      final tracks = local.read(mySpaceProvider).tracks;
      expect(tracks.length, greaterThanOrEqualTo(8));
      for (var i = 0; i + 6 <= tracks.length; i++) {
        final artists = tracks
            .sublist(i, i + 6)
            .map((track) => primaryArtistKey(track.artist))
            .toSet();
        expect(artists.length, 6);
      }
      // A non-liked artist is capped to one track per 12-track batch.
      final firstBatch = tracks.take(12).toList();
      final repeatCount = firstBatch
          .where((track) => primaryArtistKey(track.artist) == 'repeat artist')
          .length;
      expect(repeatCount, lessThanOrEqualTo(1));
    });

    test('discover keeps fresh official taste-linked music only', () async {
      await LikesRepository(db).toggle(
        const SourceTrack(
          source: 'youtube',
          id: 'liked-known',
          title: 'Hit',
          artist: 'Known Artist',
          duration: Duration(seconds: 200),
        ),
      );
      final catalog = <SourceTrack>[
        const SourceTrack(
          source: 'youtube',
          id: 'known',
          title: 'Another Known',
          artist: 'Known Artist',
          duration: Duration(seconds: 200),
          playCount: 5000000,
          isOfficial: true,
          genre: 'pop',
        ),
        const SourceTrack(
          source: 'youtube',
          id: 'fresh',
          title: 'Fresh Single',
          artist: 'Fresh Artist',
          duration: Duration(seconds: 205),
          playCount: 200000,
          isOfficial: true,
          genre: 'pop',
        ),
        const SourceTrack(
          source: 'youtube',
          id: 'underground',
          title: 'Underground Demo',
          artist: 'Nobody',
          duration: Duration(seconds: 200),
          playCount: 200000,
          genre: 'pop',
        ),
        const SourceTrack(
          source: 'youtube',
          id: 'lowplays',
          title: 'Low Plays Official',
          artist: 'Small Artist',
          duration: Duration(seconds: 200),
          playCount: 5000,
          isOfficial: true,
          genre: 'pop',
        ),
        const SourceTrack(
          source: 'youtube',
          id: 'spam',
          title: 'Type Beat 2026',
          artist: 'Beat Maker',
          duration: Duration(seconds: 200),
          playCount: 500000,
          genre: 'rap',
        ),
      ];
      final local = await containerFor(
        _CatalogSource(catalog),
        prefs: {'settings.language': 'en'},
      );
      final controller = local.read(mySpaceProvider.notifier);

      await controller.setFilters(familiarity: Familiarity.discover);

      final state = local.read(mySpaceProvider);
      expect(state.familiarity, Familiarity.discover);
      final ids = state.tracks.map((track) => track.id).toList();
      expect(ids, contains('fresh'));
      expect(ids, isNot(contains('known')));
      expect(ids, isNot(contains('underground')));
      expect(ids, isNot(contains('lowplays')));
      expect(ids, isNot(contains('spam')));
      final queries = controller.currentQueries;
      expect(
        queries.any(
          (query) =>
              query.toLowerCase().contains('new 2026') ||
              query.toLowerCase().contains('official audio'),
        ),
        isTrue,
      );
      // The liked artist is never queried as a plain direct search.
      expect(
        queries.any((query) => query.toLowerCase() == 'known artist'),
        isFalse,
      );
    });

    test('hasActiveFilters tracks rapid filter changes', () async {
      final local = await containerFor(_CatalogSource(const []));
      final controller = local.read(mySpaceProvider.notifier);
      expect(local.read(mySpaceProvider).hasActiveFilters, isFalse);
      unawaited(controller.setFilters(mood: Mood.energy));
      expect(local.read(mySpaceProvider).hasActiveFilters, isTrue);
      unawaited(controller.setFilters(mood: Mood.calm));
      unawaited(controller.setFilters(vocal: VocalFilter.remix));
      expect(local.read(mySpaceProvider).hasActiveFilters, isTrue);
      unawaited(
        controller.setFilters(
          mood: Mood.any,
          vocal: VocalFilter.any,
          language: LanguageFilter.any,
          familiarity: Familiarity.balance,
        ),
      );
      expect(local.read(mySpaceProvider).hasActiveFilters, isFalse);
    });
  });
}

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

final class _LocaleAwareSource implements MusicSource {
  int _counter = 0;
  final List<String> queries = <String>[];

  @override
  Future<List<SourceTrack>> searchTracks(
    String query, {
    int limit = 25,
    int offset = 0,
    CancelToken? cancelToken,
  }) async {
    queries.add(query);
    final russian = RegExp('[а-яА-ЯёЁ]').hasMatch(query);
    final out = <SourceTrack>[];
    for (var i = 0; i < 20; i++) {
      final n = _counter++;
      out.add(
        SourceTrack(
          source: 'youtube',
          id: '${russian ? 'ru' : 'fr'}$n',
          title: russian ? 'Песня $n' : 'Song $n',
          artist: russian ? 'Артист $n' : 'Artist $n',
          duration: const Duration(seconds: 190),
          playCount: 500000,
        ),
      );
    }
    return out;
  }

  @override
  Future<Uri> resolveStream(TrackRef ref) async =>
      Uri.parse('http://127.0.0.1:1/stream.m3u8');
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
