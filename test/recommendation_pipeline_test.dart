import 'package:dio/dio.dart';
import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:spacesound/core/audio/audio_engine.dart';
import 'package:spacesound/core/db/app_database.dart';
import 'package:spacesound/core/db/library_repository.dart';
import 'package:spacesound/core/providers/audio_providers.dart';
import 'package:spacesound/core/providers/db_providers.dart';
import 'package:spacesound/features/my_space/domain/match_score.dart';
import 'package:spacesound/features/my_space/presentation/my_space_controller.dart';
import 'package:spacesound/features/my_space/presentation/recommendation_sources.dart';
import 'package:spacesound/features/player/playback_controller.dart';
import 'package:spacesound/features/sources/music_source.dart';
import 'package:spacesound/features/sources/models/source_track.dart';

import 'fakes.dart';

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

ProviderContainer _container(
  AppDatabase db,
  MusicSource source, {
  FakeAudioEngine? engine,
}) {
  final container = ProviderContainer(
    overrides: [
      databaseProvider.overrideWithValue(db),
      audioEngineProvider.overrideWithValue(engine ?? FakeAudioEngine()),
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
  return container;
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
    'keeps only the official release and drops reuploads with other nicks',
    () async {
      final source = _CatalogSource(const [
        SourceTrack(
          source: 'youtube',
          id: 'official',
          title: 'Невеста',
          artist: 'Егор Крид',
          duration: Duration(seconds: 185),
          playCount: 5000000,
          isOfficial: true,
        ),
        SourceTrack(
          source: 'youtube',
          id: 'reup1',
          title: 'Егор Крид - Невеста (Slowed + Reverb)',
          artist: 'Кирилл',
          duration: Duration(seconds: 188),
          playCount: 1000000,
        ),
        SourceTrack(
          source: 'youtube',
          id: 'reup2',
          title: 'Егор Крид - Невеста (Official Audio) [Lyrics] HD',
          artist: 'Music Hub',
          duration: Duration(seconds: 185),
          playCount: 2000000,
        ),
        SourceTrack(
          source: 'youtube',
          id: 'reup3',
          title: 'Невеста (Slowed)',
          artist: 'Fan Channel',
          duration: Duration(seconds: 185),
          playCount: 1000000,
        ),
        SourceTrack(
          source: 'youtube',
          id: 'other',
          title: 'Другая песня',
          artist: 'Другой Артист',
          duration: Duration(seconds: 200),
          playCount: 3000000,
          isOfficial: true,
        ),
      ]);
      final container = _container(db, source);
      addTearDown(container.dispose);

      await container.read(mySpaceProvider.notifier).loadMore();

      final ids = container
          .read(mySpaceProvider)
          .tracks
          .map((track) => track.id)
          .toSet();
      expect(ids, contains('official'));
      expect(ids, contains('other'));
      expect(ids, isNot(contains('reup1')));
      expect(ids, isNot(contains('reup2')));
      expect(ids, isNot(contains('reup3')));
    },
  );

  test(
    'combined filters work as AND and refill never adds off-filter tracks',
    () async {
      final valid = <SourceTrack>[
        for (var i = 0; i < 24; i++)
          SourceTrack(
            source: 'youtube',
            id: 'valid-$i',
            title: 'Танцуй Dance $i',
            artist: 'Артист $i',
            duration: const Duration(seconds: 200),
            playCount: 500000,
            isOfficial: true,
          ),
      ];
      const invalid = <SourceTrack>[
        SourceTrack(
          source: 'youtube',
          id: 'bad-language',
          title: 'Dance Song',
          artist: 'Foreign Artist',
          duration: Duration(seconds: 200),
          playCount: 500000,
        ),
        SourceTrack(
          source: 'youtube',
          id: 'bad-mood',
          title: 'Sleep Песня',
          artist: 'Артист Сон',
          duration: Duration(seconds: 200),
          playCount: 500000,
        ),
        SourceTrack(
          source: 'youtube',
          id: 'bad-vocal',
          title: 'Dance (Instrumental)',
          artist: 'Артист Минус',
          duration: Duration(seconds: 200),
          playCount: 500000,
        ),
        SourceTrack(
          source: 'youtube',
          id: 'bad-podcast',
          title: 'Dance Podcast',
          artist: 'Артист',
          duration: Duration(seconds: 200),
          playCount: 500000,
        ),
        SourceTrack(
          source: 'youtube',
          id: 'bad-low-plays',
          title: 'Dance Песня',
          artist: 'Артист Малый',
          duration: Duration(seconds: 200),
          playCount: 500,
        ),
      ];
      final source = _CatalogSource([...valid, ...invalid]);
      final engine = FakeAudioEngine();
      final container = _container(db, source, engine: engine);
      addTearDown(container.dispose);

      final controller = container.read(mySpaceProvider.notifier);
      await controller.setFilters(
        mood: Mood.energy,
        language: LanguageFilter.ru,
        vocal: VocalFilter.vocal,
        familiarity: Familiarity.balance,
      );

      bool matches(SourceTrack track) => passesWaveFilters(
        track,
        mood: Mood.energy,
        vocal: VocalFilter.vocal,
        language: LanguageFilter.ru,
      );

      final first = container.read(mySpaceProvider).tracks;
      expect(first, isNotEmpty);
      expect(first.every(matches), isTrue);
      expect(
        first.map((track) => track.id).where((id) => id.startsWith('bad-')),
        isEmpty,
      );

      final playback = container.read(playbackProvider.notifier);
      await playback.clearWaveQueue();
      expect(container.read(playbackProvider).queue, isEmpty);

      await controller.refillQueue(5);
      final refilled = container.read(playbackProvider).queue;
      expect(refilled, isNotEmpty);
      expect(refilled.every(matches), isTrue);
      expect(
        refilled.map((track) => track.id).where((id) => id.startsWith('bad-')),
        isEmpty,
      );
    },
  );

  test(
    'favorites never place one artist twice in a row while another exists',
    () async {
      await LikesRepository(db).toggle(
        const SourceTrack(
          source: 'soundcloud',
          id: 'like-a',
          title: 'Liked A',
          artist: 'Artist A',
        ),
      );
      await LikesRepository(db).toggle(
        const SourceTrack(
          source: 'soundcloud',
          id: 'like-b',
          title: 'Liked B',
          artist: 'Artist B',
        ),
      );
      final catalog = <SourceTrack>[
        for (var i = 0; i < 12; i++)
          SourceTrack(
            source: 'youtube',
            id: 'a-$i',
            title: 'Song A $i',
            artist: 'Artist A',
            duration: const Duration(seconds: 190),
            playCount: 5000000,
            isOfficial: true,
          ),
        for (var i = 0; i < 12; i++)
          SourceTrack(
            source: 'youtube',
            id: 'b-$i',
            title: 'Song B $i',
            artist: 'Artist B',
            duration: const Duration(seconds: 190),
            playCount: 4000000,
            isOfficial: true,
          ),
      ];
      final container = _container(
        db,
        _CatalogSource(catalog),
        engine: FakeAudioEngine(),
      );
      addTearDown(container.dispose);

      await container
          .read(mySpaceProvider.notifier)
          .setFilters(familiarity: Familiarity.favorites);

      final tracks = container.read(mySpaceProvider).tracks;
      expect(tracks.length, greaterThanOrEqualTo(8));
      expect(
        tracks.every(
          (track) => track.artist == 'Artist A' || track.artist == 'Artist B',
        ),
        isTrue,
      );
      for (var i = 1; i < tracks.length; i++) {
        expect(
          normalizeText(tracks[i].artist),
          isNot(normalizeText(tracks[i - 1].artist)),
        );
      }
    },
  );
}
