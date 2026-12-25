import 'package:dio/dio.dart';
import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:spacesound/core/audio/audio_engine.dart';
import 'package:spacesound/core/db/app_database.dart';
import 'package:spacesound/core/db/library_repository.dart';
import 'package:spacesound/core/providers/audio_providers.dart';
import 'package:spacesound/core/providers/db_providers.dart';
import 'package:spacesound/features/my_space/domain/filter_adaptation.dart';
import 'package:spacesound/features/my_space/domain/match_score.dart';
import 'package:spacesound/features/my_space/presentation/my_space_controller.dart';
import 'package:spacesound/features/my_space/presentation/recommendation_sources.dart';
import 'package:spacesound/features/sources/music_source.dart';
import 'package:spacesound/features/sources/models/source_track.dart';

import 'fakes.dart';

final class _QueryAwareSource implements MusicSource {
  _QueryAwareSource(this.handler);

  final List<SourceTrack> Function(String query, int offset, int limit) handler;
  final List<String> queries = <String>[];

  @override
  Future<List<SourceTrack>> searchTracks(
    String query, {
    int limit = 25,
    int offset = 0,
    CancelToken? cancelToken,
  }) async {
    queries.add(query);
    return handler(query, offset, limit);
  }

  @override
  Future<Uri> resolveStream(TrackRef ref) async =>
      Uri.parse('http://127.0.0.1:1/stream.mp3');
}

ProviderContainer _container(
  AppDatabase db,
  RecommendationSourceKind kind,
  MusicSource source,
) => ProviderContainer(
  overrides: [
    databaseProvider.overrideWithValue(db),
    audioEngineProvider.overrideWithValue(FakeAudioEngine()),
    recommendationSourcesProvider.overrideWith(
      (ref) async => RecommendationSources([
        RecommendationSourceEntry(kind: kind, source: source),
      ]),
    ),
  ],
);

String _queryOf(String executed) {
  final index = executed.indexOf(':');
  return index < 0 ? executed : executed.substring(index + 1);
}

List<SourceTrack> _combinedCatalog() => [
  for (var i = 0; i < 12; i++)
    SourceTrack(
      source: 'youtube',
      id: 'valid-$i',
      title: 'Dance Party Remix $i',
      artist: 'Fresh Artist ${i % 6}',
      genre: 'pop',
      tags: const ['pop', 'dance', 'remix'],
      duration: const Duration(seconds: 200),
      playCount: 1000000,
      isOfficial: true,
    ),
  // Wrong genre: pop filter must reject metal metadata.
  const SourceTrack(
    source: 'youtube',
    id: 'bad-genre',
    title: 'Metal Noise Remix',
    artist: 'Fresh Genre',
    genre: 'metal',
    tags: ['metal', 'remix'],
    duration: Duration(seconds: 200),
    playCount: 1000000,
    isOfficial: true,
  ),
  // Quiet words never fit an Energy wave.
  const SourceTrack(
    source: 'youtube',
    id: 'bad-mood',
    title: 'Sleep Ambient Remix',
    artist: 'Fresh Mood',
    genre: 'pop',
    tags: ['pop', 'remix'],
    duration: Duration(seconds: 200),
    playCount: 1000000,
    isOfficial: true,
  ),
  // No remix marker.
  const SourceTrack(
    source: 'youtube',
    id: 'bad-vocal',
    title: 'Dance Party',
    artist: 'Fresh Vocal',
    genre: 'pop',
    tags: ['pop', 'dance'],
    duration: Duration(seconds: 200),
    playCount: 1000000,
    isOfficial: true,
  ),
  // Fully Cyrillic track in a foreign-language wave.
  const SourceTrack(
    source: 'youtube',
    id: 'bad-language',
    title: 'Танцуй Ремикс',
    artist: 'Русский Артист',
    genre: 'pop',
    tags: ['pop', 'dance', 'remix'],
    duration: Duration(seconds: 200),
    playCount: 1000000,
    isOfficial: true,
  ),
  // Liked artist: excluded from Discover.
  const SourceTrack(
    source: 'youtube',
    id: 'bad-known',
    title: 'Dance Party Remix Known',
    artist: 'Known Artist',
    genre: 'pop',
    tags: ['pop', 'dance', 'remix'],
    duration: Duration(seconds: 200),
    playCount: 1000000,
    isOfficial: true,
  ),
];

void main() {
  late AppDatabase db;

  setUp(() {
    db = AppDatabase(NativeDatabase.memory());
  });

  tearDown(() async {
    await db.close();
  });

  group('adaptRecommendationQuery', () {
    const sources = <String>[
      'youtubeMusic',
      'piped',
      'deezer',
      'rusmp3',
      'soundcloud',
    ];

    test('every filter changes the query for every source', () {
      for (final source in sources) {
        String adapt({
          Mood mood = Mood.any,
          VocalFilter vocal = VocalFilter.any,
          LanguageFilter language = LanguageFilter.any,
          Familiarity familiarity = Familiarity.balance,
          String genre = '',
        }) => adaptRecommendationQuery(
          'Seed Artist',
          sourceKind: source,
          mood: mood,
          vocal: vocal,
          language: language,
          familiarity: familiarity,
          genre: genre,
        );

        final baseline = adapt();
        expect(baseline, 'Seed Artist', reason: source);

        final mood = adapt(mood: Mood.energy);
        expect(mood, contains('dance electronic up beat'), reason: source);
        expect(mood, isNot(baseline), reason: source);

        final genre = adapt(genre: 'rock');
        expect(genre.toLowerCase(), contains('rock'), reason: source);
        expect(genre, isNot(baseline), reason: source);

        final remix = adapt(vocal: VocalFilter.remix);
        expect(remix.toLowerCase(), contains('remix'), reason: source);
        expect(remix, isNot(baseline), reason: source);

        final vocal = adapt(vocal: VocalFilter.vocal);
        expect(vocal.toLowerCase(), contains('vocal'), reason: source);
        expect(vocal, isNot(baseline), reason: source);

        final ru = adapt(language: LanguageFilter.ru);
        expect(containsCyrillic(ru), isTrue, reason: source);
        expect(ru, isNot(baseline), reason: source);

        final foreign = adapt(language: LanguageFilter.foreign);
        expect(foreign.toLowerCase(), contains('english'), reason: source);
        expect(foreign, isNot(baseline), reason: source);

        final discover = adapt(familiarity: Familiarity.discover);
        expect(discover.toLowerCase(), contains('new'), reason: source);
        expect(discover, isNot(baseline), reason: source);

        final favorites = adapt(familiarity: Familiarity.favorites);
        expect(favorites.toLowerCase(), contains('hits'), reason: source);
        expect(favorites, isNot(baseline), reason: source);
      }
    });

    test('does not duplicate filter terms already present in the query', () {
      final query = adaptRecommendationQuery(
        'rock dance electronic up beat remix english new',
        sourceKind: 'youtubeMusic',
        mood: Mood.energy,
        vocal: VocalFilter.remix,
        language: LanguageFilter.foreign,
        familiarity: Familiarity.discover,
        genre: 'rock',
      );
      expect('rock'.allMatches(query.toLowerCase()).length, 1);
      expect('remix'.allMatches(query.toLowerCase()).length, 1);
      expect('english'.allMatches(query.toLowerCase()).length, 1);
      expect('new'.allMatches(query.toLowerCase()).length, 1);
    });

    test('Sleep preset adapts queries to calming soundscapes', () {
      final query = adaptRecommendationQuery(
        'Seed Artist',
        sourceKind: 'youtubeMusic',
        mood: Mood.sleep,
        vocal: VocalFilter.any,
        language: LanguageFilter.any,
        familiarity: Familiarity.balance,
        genre: '',
      );
      final lowered = query.toLowerCase();
      expect(lowered, contains('sleep'));
      expect(lowered, contains('white noise'));
      expect(lowered, contains('brown noise'));
      expect(lowered, contains('pink noise'));
      expect(lowered, contains('rain'));
      expect(lowered, contains('thunderstorm'));
      expect(lowered, contains('ocean waves'));
      expect(lowered, contains('fireplace'));
      expect(lowered, contains('sleepy ambient'));
    });
  });

  group('My Space filters across every recommendation source', () {
    for (final kind in RecommendationSourceKind.values.where(
      (kind) => kind != RecommendationSourceKind.rusmp3,
    )) {
      test(
        '${kind.name}: combined filters are adapted and post-filtered',
        () async {
          const liked = SourceTrack(
            source: 'youtube',
            id: 'liked-known',
            title: 'Танцуй (Remix)',
            artist: 'Known Artist',
            genre: 'pop',
            tags: ['pop', 'dance', 'remix'],
            duration: Duration(seconds: 200),
            playCount: 1000000,
            isOfficial: true,
          );
          await LikesRepository(db).toggle(liked);
          final catalog = _combinedCatalog();
          final source = _QueryAwareSource(
            (query, offset, limit) =>
                catalog.skip(offset).take(limit).toList(growable: false),
          );
          final container = _container(db, kind, source);
          addTearDown(container.dispose);

          final controller = container.read(mySpaceProvider.notifier);
          await controller.setFilters(
            mood: Mood.energy,
            genre: 'pop',
            vocal: VocalFilter.remix,
            language: LanguageFilter.foreign,
            familiarity: Familiarity.discover,
          );

          final tracks = container.read(mySpaceProvider).tracks;
          expect(tracks, isNotEmpty, reason: kind.name);
          expect(
            tracks.every((track) => track.id.startsWith('valid-')),
            isTrue,
            reason:
                '${kind.name} leaked off-filter tracks: '
                '${tracks.map((track) => track.id).join(', ')}',
          );
          expect(
            tracks.every(
              (track) => passesWaveFilters(
                track,
                mood: Mood.energy,
                genre: 'pop',
                vocal: VocalFilter.remix,
                language: LanguageFilter.foreign,
              ),
            ),
            isTrue,
          );

          expect(controller.executedQueries, isNotEmpty, reason: kind.name);
          for (final executed in controller.executedQueries) {
            final query = _queryOf(executed).toLowerCase();
            expect(query, contains('pop'), reason: executed);
            expect(query, contains('remix'), reason: executed);
            expect(query, contains('english'), reason: executed);
            expect(
              query,
              contains('dance electronic up beat'),
              reason: executed,
            );
            expect(
              query.contains('new') || query.contains('нов'),
              isTrue,
              reason: executed,
            );
          }
        },
      );

      test(
        '${kind.name}: switching genre visibly changes selections',
        () async {
          final rock = [
            for (var i = 0; i < 12; i++)
              SourceTrack(
                source: 'youtube',
                id: 'rock-$i',
                title: 'Rock Song $i',
                artist: 'Rock Band ${i % 6}',
                genre: 'rock',
                tags: const ['rock'],
                duration: const Duration(seconds: 200),
                playCount: 1000000,
                isOfficial: true,
              ),
          ];
          final pop = [
            for (var i = 0; i < 12; i++)
              SourceTrack(
                source: 'youtube',
                id: 'pop-$i',
                title: 'Pop Song $i',
                artist: 'Pop Star ${i % 6}',
                genre: 'pop',
                tags: const ['pop'],
                duration: const Duration(seconds: 200),
                playCount: 1000000,
                isOfficial: true,
              ),
          ];
          final source = _QueryAwareSource((query, offset, limit) {
            final lowered = query.toLowerCase();
            final selected = lowered.contains('rock')
                ? rock
                : lowered.contains('pop')
                ? pop
                : const <SourceTrack>[];
            return selected.skip(offset).take(limit).toList(growable: false);
          });
          final container = _container(db, kind, source);
          addTearDown(container.dispose);
          final controller = container.read(mySpaceProvider.notifier);

          await controller.setFilters(genre: 'rock');
          final rockTracks = container.read(mySpaceProvider).tracks;
          expect(rockTracks, isNotEmpty, reason: kind.name);
          expect(
            rockTracks.every((track) => track.id.startsWith('rock-')),
            isTrue,
            reason: kind.name,
          );
          expect(controller.executedQueries, isNotEmpty, reason: kind.name);
          expect(
            controller.executedQueries.every(
              (query) => _queryOf(query).toLowerCase().contains('rock'),
            ),
            isTrue,
            reason: kind.name,
          );
          final rockExecuted = List<String>.from(controller.executedQueries);

          await controller.setFilters(genre: 'pop');
          final popTracks = container.read(mySpaceProvider).tracks;
          expect(popTracks, isNotEmpty, reason: kind.name);
          expect(
            popTracks.every((track) => track.id.startsWith('pop-')),
            isTrue,
            reason: kind.name,
          );
          expect(controller.executedQueries, isNot(rockExecuted));
          expect(
            controller.executedQueries.every(
              (query) => _queryOf(query).toLowerCase().contains('pop'),
            ),
            isTrue,
            reason: kind.name,
          );
        },
      );
    }

    test(
      'Sleep preset returns only calming audio and skips 8 min cap',
      () async {
        const rain = SourceTrack(
          source: 'youtube',
          id: 'sleep-rain',
          title: 'Heavy Rain Sounds for Sleep',
          artist: 'Nature Sounds',
          duration: Duration(minutes: 30),
          playCount: 1000000,
        );
        const brown = SourceTrack(
          source: 'youtube',
          id: 'sleep-brown',
          title: 'Brown Noise 10 Hours',
          artist: 'Sleep Lab',
          duration: Duration(minutes: 10),
          playCount: 1000000,
        );
        const song = SourceTrack(
          source: 'youtube',
          id: 'regular-song',
          title: 'Dance Hit',
          artist: 'Pop Star',
          genre: 'pop',
          duration: Duration(seconds: 200),
          playCount: 1000000,
        );
        final source = _QueryAwareSource(
          (query, offset, limit) => [
            rain,
            brown,
            song,
          ].skip(offset).take(limit).toList(growable: false),
        );
        final container = _container(
          db,
          RecommendationSourceKind.youtubeMusic,
          source,
        );
        addTearDown(container.dispose);

        final controller = container.read(mySpaceProvider.notifier);
        await controller.setFilters(mood: Mood.sleep);

        final tracks = container.read(mySpaceProvider).tracks;
        expect(
          tracks.map((track) => track.id),
          unorderedEquals(['sleep-rain', 'sleep-brown']),
        );
        expect(tracks.any((track) => track.id == 'regular-song'), isFalse);
        expect(controller.executedQueries, isNotEmpty);
        final executed = controller.executedQueries.join(' ').toLowerCase();
        expect(executed, contains('sleep'));
        expect(
          executed.contains('white noise') ||
              executed.contains('brown noise') ||
              executed.contains('pink noise') ||
              executed.contains('rain'),
          isTrue,
        );
      },
    );
  });
}
