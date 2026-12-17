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
import 'package:spacesound/features/my_space/domain/taste_profile.dart';
import 'package:spacesound/features/my_space/domain/track_fingerprint.dart';
import 'package:spacesound/features/my_space/presentation/my_space_controller.dart';
import 'package:spacesound/features/my_space/presentation/recommendation_sources.dart';
import 'package:spacesound/features/player/playback_controller.dart';
import 'package:spacesound/features/sources/music_source.dart';
import 'package:spacesound/features/sources/models/source_track.dart';

import 'fakes.dart';

const _song = SourceTrack(
  source: 'youtube',
  id: 'a1',
  title: 'Song',
  artist: 'Artist A',
  genre: 'pop',
  tags: ['pop', 'dance'],
  duration: Duration(seconds: 200),
);
const _reupload = SourceTrack(
  source: 'youtube',
  id: 'a2',
  title: 'Song (Official Audio)',
  artist: 'Artist A',
  duration: Duration(seconds: 201),
);
const _other = SourceTrack(
  source: 'youtube',
  id: 'b1',
  title: 'Other Song',
  artist: 'Artist B',
  duration: Duration(seconds: 190),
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

void main() {
  late AppDatabase db;

  setUp(() {
    db = AppDatabase(NativeDatabase.memory());
  });

  tearDown(() async {
    await db.close();
  });

  test(
    'like and dislike exclude each other and store the fingerprint',
    () async {
      final likes = LikesRepository(db);
      final dislikes = DislikesRepository(db);

      expect(await likes.toggle(_song), isTrue);
      expect(await likes.isLiked(_song.ref), isTrue);

      expect(await dislikes.toggle(_song), isTrue);
      expect(await likes.isLiked(_song.ref), isFalse);
      expect(await likes.all(), isEmpty);
      final rows = await dislikes.all();
      expect(rows.single.fingerprint, trackFingerprint(_song));
      expect(rows.single.artist, 'Artist A');
      expect(rows.single.genre, 'pop');
      expect(rows.single.tags, 'pop,dance');
      expect(await dislikes.isDisliked(_reupload), isTrue);

      // A like removes the dislike of the same recording.
      expect(await likes.toggle(_song), isTrue);
      expect(await dislikes.all(), isEmpty);
      expect(await dislikes.isDisliked(_song), isFalse);
    },
  );

  test(
    'dislike skips to the next track and removes reuploads from the queue',
    () async {
      final engine = FakeAudioEngine();
      final container = ProviderContainer(
        overrides: [
          databaseProvider.overrideWithValue(db),
          audioEngineProvider.overrideWithValue(engine),
        ],
      );
      addTearDown(container.dispose);
      const third = SourceTrack(
        source: 'youtube',
        id: 'c1',
        title: 'Third Song',
        artist: 'Artist C',
        duration: Duration(seconds: 180),
      );
      final controller = container.read(playbackProvider.notifier);
      await controller.playAll([_song, _reupload, third]);
      expect(container.read(playbackProvider).current?.id, 'a1');
      await controller.toggleLike();
      expect(container.read(playbackProvider).liked, isTrue);

      await controller.toggleDislike();

      final state = container.read(playbackProvider);
      expect(state.current?.id, 'c1');
      expect(state.queue.map((t) => t.id), ['c1']);
      expect(engine.loaded.last.sourceId, 'c1');
      expect(await LikesRepository(db).all(), isEmpty);
      expect((await DislikesRepository(db).all()).single.sourceId, 'a1');
    },
  );

  test('a like after a dislike clears the dislike flag', () async {
    final engine = FakeAudioEngine();
    final container = ProviderContainer(
      overrides: [
        databaseProvider.overrideWithValue(db),
        audioEngineProvider.overrideWithValue(engine),
      ],
    );
    addTearDown(container.dispose);
    await DislikesRepository(db).add(_song);

    final controller = container.read(playbackProvider.notifier);
    await controller.playAll([_song]);
    expect(container.read(playbackProvider).disliked, isTrue);

    await controller.toggleLike();
    final state = container.read(playbackProvider);
    expect(state.liked, isTrue);
    expect(state.disliked, isFalse);
    expect(await DislikesRepository(db).all(), isEmpty);
  });

  test('My Space never returns a disliked track or its reupload', () async {
    final source = _CatalogSource(const [_song, _reupload, _other]);
    final container = ProviderContainer(
      overrides: [
        databaseProvider.overrideWithValue(db),
        audioEngineProvider.overrideWithValue(FakeAudioEngine()),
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
    await DislikesRepository(db).add(_song);

    await container.read(mySpaceProvider.notifier).loadMore();

    final ids = container
        .read(mySpaceProvider)
        .tracks
        .map((track) => track.id)
        .toSet();
    expect(ids, contains('b1'));
    expect(ids, isNot(contains('a1')));
    expect(ids, isNot(contains('a2')));
    // The long-term profile remembers the artist penalty.
    final taste = container.read(tasteStoreProvider);
    expect(taste.artistWeight('Artist A'), lessThanOrEqualTo(-20));
  });

  test(
    'dislike lowers the artist score and records a negative weight',
    () async {
      const base = SourceTrack(
        source: 'youtube',
        id: 'x',
        title: 'Song',
        artist: 'Artist A',
        genre: 'pop',
        tags: ['pop'],
        duration: Duration(seconds: 200),
        playCount: 1000000,
      );
      int score({int bias = 0}) => matchScore(
        track: base,
        likedArtists: const {},
        historyArtists: const {},
        likedTitles: const {},
        mood: Mood.any,
        artistBias: bias,
      );
      expect(score(bias: -20), score() - 20);

      final container = ProviderContainer(
        overrides: [
          databaseProvider.overrideWithValue(db),
          audioEngineProvider.overrideWithValue(FakeAudioEngine()),
        ],
      );
      addTearDown(container.dispose);
      final controller = container.read(mySpaceProvider.notifier);
      await controller.handleDislike(_song);
      final taste = container.read(tasteStoreProvider);
      expect(taste.artistWeight('Artist A'), lessThanOrEqualTo(-20));
      // A repeated dislike of the same artist makes the penalty stronger.
      final first = taste.artistWeight('Artist A');
      await controller.handleDislike(
        const SourceTrack(
          source: 'youtube',
          id: 'a9',
          title: 'Another Song',
          artist: 'Artist A',
        ),
      );
      expect(taste.artistWeight('Artist A'), lessThan(first));
      expect(first, lessThanOrEqualTo(-30));
    },
  );

  test(
    'disliking purges other songs by the same primary artist from queue',
    () async {
      const tracks = [
        SourceTrack(
          source: 'youtube',
          id: 'a1',
          title: 'A One',
          artist: 'Artist A',
        ),
        SourceTrack(
          source: 'youtube',
          id: 'a2',
          title: 'A Two',
          artist: 'Artist A',
        ),
        SourceTrack(
          source: 'youtube',
          id: 'b1',
          title: 'B One',
          artist: 'Artist B',
        ),
        SourceTrack(
          source: 'youtube',
          id: 'a3',
          title: 'A Three',
          artist: 'Artist A feat. Guest',
        ),
        SourceTrack(
          source: 'youtube',
          id: 'c1',
          title: 'C One',
          artist: 'Artist C',
        ),
      ];
      final engine = FakeAudioEngine();
      final container = ProviderContainer(
        overrides: [
          databaseProvider.overrideWithValue(db),
          audioEngineProvider.overrideWithValue(engine),
        ],
      );
      addTearDown(container.dispose);
      final controller = container.read(playbackProvider.notifier);
      await controller.playAll(tracks);

      await controller.toggleDislike();

      final state = container.read(playbackProvider);
      expect(state.current?.id, 'b1');
      expect(state.queue.map((track) => track.id), ['b1', 'c1']);
      expect(engine.loaded.last.sourceId, 'b1');
    },
  );

  test(
    'disliking removes the artist from the visible wave and future picks',
    () async {
      final catalog = <SourceTrack>[
        for (var i = 0; i < 3; i++)
          SourceTrack(
            source: 'soundcloud',
            id: 'a$i',
            title: 'A Song $i',
            artist: 'Artist A',
            duration: const Duration(seconds: 200),
            playCount: 500000,
          ),
        for (var i = 0; i < 24; i++)
          SourceTrack(
            source: 'soundcloud',
            id: 'b$i',
            title: 'B Song $i',
            artist: 'Artist B$i',
            duration: const Duration(seconds: 190),
            playCount: 500000,
          ),
      ];
      final source = _CatalogSource(catalog);
      final container = ProviderContainer(
        overrides: [
          databaseProvider.overrideWithValue(db),
          audioEngineProvider.overrideWithValue(FakeAudioEngine()),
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
      final mySpace = container.read(mySpaceProvider.notifier);
      await mySpace.loadMore();
      final before = container.read(mySpaceProvider).tracks;
      final disliked = before.firstWhere(
        (track) => primaryArtistKey(track.artist) == 'artist a',
      );

      await mySpace.handleDislike(disliked);

      final after = container.read(mySpaceProvider).tracks;
      expect(
        after.where((track) => primaryArtistKey(track.artist) == 'artist a'),
        isEmpty,
      );
      final upcoming = await mySpace.upcoming(count: 6);
      expect(
        upcoming.where((track) => primaryArtistKey(track.artist) == 'artist a'),
        isEmpty,
      );
    },
  );
}
