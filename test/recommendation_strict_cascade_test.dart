import 'package:dio/dio.dart';
import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:spacesound/core/audio/audio_engine.dart';
import 'package:spacesound/core/db/app_database.dart';
import 'package:spacesound/core/providers/db_providers.dart';
import 'package:spacesound/features/my_space/presentation/my_space_controller.dart';
import 'package:spacesound/features/my_space/presentation/recommendation_sources.dart';
import 'package:spacesound/features/sources/music_source.dart';
import 'package:spacesound/features/sources/models/source_track.dart';

import 'fakes.dart';

final class _ThrowingSource implements MusicSource {
  @override
  Future<List<SourceTrack>> searchTracks(
    String query, {
    int limit = 25,
    int offset = 0,
    CancelToken? cancelToken,
  }) async => throw StateError('service unavailable');

  @override
  Future<Uri> resolveStream(TrackRef ref) async =>
      throw StateError('service unavailable');
}

List<SourceTrack> _catalog(String source, String prefix, {int count = 24}) => [
  for (var i = 0; i < count; i++)
    SourceTrack(
      source: source,
      id: '$prefix$i',
      title: '$prefix Song $i',
      artist: 'Artist $prefix $i',
      duration: const Duration(seconds: 200),
      playCount: 500000 + i,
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

  test(
    'a working YouTube Music never mixes SoundCloud into the wave',
    () async {
      final youtube = FakeMusicSource(_catalog('youtube', 'yt'));
      final soundcloud = FakeMusicSource(_catalog('soundcloud', 'sc'));
      final container = ProviderContainer(
        overrides: [
          databaseProvider.overrideWithValue(db),
          recommendationSourcesProvider.overrideWith(
            (ref) async => RecommendationSources([
              RecommendationSourceEntry(
                kind: RecommendationSourceKind.youtubeMusic,
                source: youtube,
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

      await container.read(mySpaceProvider.notifier).loadMore();

      final tracks = container.read(mySpaceProvider).tracks;
      expect(tracks, isNotEmpty);
      expect(tracks.every((track) => track.source == 'youtube'), isTrue);
      expect(youtube.queries, isNotEmpty);
      expect(soundcloud.queries, isEmpty);
      expect(
        container.read(mySpaceProvider.notifier).activeRecommendationSource,
        RecommendationSourceKind.youtubeMusic,
      );
    },
  );

  test(
    'when YouTube Music fails only the next ranked source is used',
    () async {
      final deezerCalls = <String>[];
      final deezer = FakeMusicSource(_catalog('deezer', 'dz'));
      final soundcloud = FakeMusicSource(_catalog('soundcloud', 'sc'));
      final container = ProviderContainer(
        overrides: [
          databaseProvider.overrideWithValue(db),
          recommendationSourcesProvider.overrideWith(
            (ref) async => RecommendationSources([
              RecommendationSourceEntry(
                kind: RecommendationSourceKind.youtubeMusic,
                source: _ThrowingSource(),
              ),
              RecommendationSourceEntry(
                kind: RecommendationSourceKind.deezer,
                source: deezer,
                artistRadioLoader: (artist) async {
                  deezerCalls.add(artist);
                  return const [];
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

      await container.read(mySpaceProvider.notifier).loadMore();

      final tracks = container.read(mySpaceProvider).tracks;
      expect(tracks, isNotEmpty);
      expect(tracks.every((track) => track.source == 'deezer'), isTrue);
      expect(soundcloud.queries, isEmpty);
      expect(
        container.read(mySpaceProvider.notifier).activeRecommendationSource,
        RecommendationSourceKind.deezer,
      );
    },
  );

  test('the pinned source stays active even on empty later pages', () async {
    final youtube = FakeMusicSource(_catalog('youtube', 'yt', count: 3));
    final soundcloud = FakeMusicSource(_catalog('soundcloud', 'sc'));
    final container = ProviderContainer(
      overrides: [
        databaseProvider.overrideWithValue(db),
        recommendationSourcesProvider.overrideWith(
          (ref) async => RecommendationSources([
            RecommendationSourceEntry(
              kind: RecommendationSourceKind.youtubeMusic,
              source: youtube,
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

    await container.read(mySpaceProvider.notifier).loadMore();
    await container.read(mySpaceProvider.notifier).upcoming(count: 5);

    final tracks = container.read(mySpaceProvider).tracks;
    expect(tracks.every((track) => track.source == 'youtube'), isTrue);
    expect(soundcloud.queries, isEmpty);
    expect(
      container.read(mySpaceProvider.notifier).activeRecommendationSource,
      RecommendationSourceKind.youtubeMusic,
    );
  });

  test('a pinned chart source blocks fallback graph mixing', () async {
    final youtube = FakeMusicSource(_catalog('youtube', 'yt'));
    final deezer = FakeMusicSource(_catalog('deezer', 'dz'));
    var deezerGraphCalls = 0;
    final container = ProviderContainer(
      overrides: [
        databaseProvider.overrideWithValue(db),
        recommendationSourcesProvider.overrideWith(
          (ref) async => RecommendationSources([
            RecommendationSourceEntry(
              kind: RecommendationSourceKind.youtubeMusic,
              source: youtube,
              chartLoader: () async => _catalog('youtube', 'chart', count: 8),
            ),
            RecommendationSourceEntry(
              kind: RecommendationSourceKind.deezer,
              source: deezer,
              artistRadioLoader: (artist) async {
                deezerGraphCalls++;
                return _catalog('deezer', 'graph', count: 12);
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
    // Chart seeds pin YouTube Music; the lower-ranked Deezer graph must not
    // inject its tracks into the same wave, and search stays on YouTube too.
    expect(tracks.every((track) => track.source == 'youtube'), isTrue);
    expect(deezerGraphCalls, 0);
    expect(deezer.queries, isEmpty);
    expect(
      container.read(mySpaceProvider.notifier).activeRecommendationSource,
      RecommendationSourceKind.youtubeMusic,
    );
  });

  test(
    'a failed YouTube Music radio does not pre-pin a fallback graph',
    () async {
      final youtube = FakeMusicSource(_catalog('youtube', 'yt'));
      final deezer = FakeMusicSource(_catalog('deezer', 'dz'));
      var deezerGraphCalls = 0;
      final container = ProviderContainer(
        overrides: [
          databaseProvider.overrideWithValue(db),
          recommendationSourcesProvider.overrideWith(
            (ref) async => RecommendationSources([
              RecommendationSourceEntry(
                kind: RecommendationSourceKind.youtubeMusic,
                source: youtube,
                chartLoader: () async => _catalog('youtube', 'chart', count: 8),
                radioLoader: (seed) async => throw StateError('radio down'),
              ),
              RecommendationSourceEntry(
                kind: RecommendationSourceKind.deezer,
                source: deezer,
                artistRadioLoader: (artist) async {
                  deezerGraphCalls++;
                  return _catalog('deezer', 'graph', count: 12);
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
      expect(tracks.every((track) => track.source == 'youtube'), isTrue);
      expect(deezerGraphCalls, 0);
      expect(deezer.queries, isEmpty);
      expect(
        container.read(mySpaceProvider.notifier).activeRecommendationSource,
        RecommendationSourceKind.youtubeMusic,
      );
    },
  );
}
