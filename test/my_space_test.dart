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
import 'package:spacesound/features/player/playback_controller.dart';
import 'package:spacesound/features/sources/music_source.dart';
import 'package:spacesound/features/sources/models/source_track.dart';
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

  test('falls back to the mood genre without likes and history', () async {
    final controller = container.read(mySpaceProvider.notifier);
    await controller.loadMore();

    expect(
      container.read(mySpaceProvider.notifier).currentQueries,
      anyElement(contains('ambient')),
    );
  });

  test('wave auto-loads when next is pressed repeatedly', () async {
    final audioEngine = FakeAudioEngine();
    final source = InfiniteFakeMusicSource();
    final localContainer = ProviderContainer(
      overrides: [
        databaseProvider.overrideWithValue(db),
        soundCloudSourceProvider.overrideWith((ref) async => source),
        audioEngineProvider.overrideWithValue(audioEngine),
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
