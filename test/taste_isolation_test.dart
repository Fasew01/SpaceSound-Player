import 'dart:async';

import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:spacesound/core/db/app_database.dart';
import 'package:spacesound/core/providers/audio_providers.dart';
import 'package:spacesound/core/providers/db_providers.dart';
import 'package:spacesound/features/my_space/domain/match_score.dart';
import 'package:spacesound/features/my_space/domain/taste_profile.dart';
import 'package:spacesound/features/my_space/presentation/my_space_controller.dart';
import 'package:spacesound/features/my_space/presentation/recommendation_sources.dart';
import 'package:spacesound/features/player/listen_tracker.dart';
import 'package:spacesound/features/player/playback_controller.dart';
import 'package:spacesound/features/sources/models/source_track.dart';

import 'fakes.dart';

const _song = SourceTrack(
  source: 'soundcloud',
  id: 'song-1',
  title: 'Ночной город',
  artist: 'Обычный Артист',
  duration: Duration(seconds: 200),
);

const _rain = SourceTrack(
  source: 'soundcloud',
  id: 'rain-1',
  title: 'Heavy Rain Sounds',
  artist: 'Sleep Studio',
  duration: Duration(seconds: 900),
);

void main() {
  late AppDatabase db;
  late TasteStore taste;
  late ProviderContainer container;

  setUp(() {
    db = AppDatabase(NativeDatabase.memory());
    taste = TasteStore();
    container = ProviderContainer(
      overrides: [
        databaseProvider.overrideWithValue(db),
        tasteStoreProvider.overrideWithValue(taste),
        audioEngineProvider.overrideWithValue(FakeAudioEngine()),
        recommendationSourcesProvider.overrideWith(
          (ref) async => RecommendationSources([
            RecommendationSourceEntry(
              kind: RecommendationSourceKind.soundcloud,
              source: FakeMusicSource(const [_song, _rain]),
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

  test('Sleep wave plays do not change the taste profile or history', () async {
    final controller = container.read(mySpaceProvider.notifier);
    unawaited(controller.setFilters(mood: Mood.sleep));
    expect(container.read(mySpaceProvider).hasActiveFilters, isTrue);

    final playback = container.read(playbackProvider.notifier);
    await playback.playAll(const [_rain], index: 0, wave: true);
    expect(container.read(playbackProvider).wave, isTrue);

    controller.handleListenSignal(_rain, ListenSignal.completed75);
    await controller.handleLike(_rain, liked: true);

    expect(taste.artistWeights, isEmpty);
    expect(taste.tagWeights, isEmpty);
    expect(taste.artistWeight('Sleep Studio'), 0);

    final history = await container.read(historyRepositoryProvider).recent();
    expect(history, isEmpty);
  });

  test('a plain wave still teaches the profile', () async {
    final controller = container.read(mySpaceProvider.notifier);
    expect(container.read(mySpaceProvider).hasActiveFilters, isFalse);

    final playback = container.read(playbackProvider.notifier);
    await playback.playAll(const [_song], index: 0, wave: true);

    controller.handleListenSignal(_song, ListenSignal.completed75);
    await controller.handleLike(_song, liked: true);

    expect(taste.artistWeight('Обычный Артист'), greaterThan(0));
    final history = await container.read(historyRepositoryProvider).recent();
    expect(history, isNotEmpty);
  });

  test('long and soundscape tracks are never seeds', () {
    expect(MySpaceController.isBackgroundTrack(_rain), isTrue);
    const long = SourceTrack(
      source: 'youtube',
      id: 'long',
      title: 'Live Session',
      artist: 'Band',
      duration: Duration(minutes: 12),
    );
    expect(MySpaceController.isBackgroundTrack(long), isTrue);
    expect(MySpaceController.isBackgroundTrack(_song), isFalse);
  });
}
