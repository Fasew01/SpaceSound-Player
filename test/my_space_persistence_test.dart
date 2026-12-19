import 'package:dio/dio.dart';
import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:spacesound/app.dart';
import 'package:spacesound/core/audio/audio_engine.dart';
import 'package:spacesound/core/db/app_database.dart';
import 'package:spacesound/core/providers/audio_providers.dart';
import 'package:spacesound/core/providers/db_providers.dart';
import 'package:spacesound/core/providers/network_providers.dart';
import 'package:spacesound/core/providers/settings_providers.dart';
import 'package:spacesound/core/storage/settings_repository.dart';
import 'package:spacesound/features/my_space/presentation/my_space_controller.dart';
import 'package:spacesound/features/my_space/presentation/recommendation_sources.dart';
import 'package:spacesound/features/sources/music_source.dart';
import 'package:spacesound/features/sources/models/source_track.dart';

import 'fakes.dart';

const _tracks = <SourceTrack>[
  SourceTrack(
    source: 'soundcloud',
    id: 'keep-1',
    title: 'Keep One',
    artist: 'Artist A',
    duration: Duration(seconds: 210),
  ),
  SourceTrack(
    source: 'soundcloud',
    id: 'keep-2',
    title: 'Keep Two',
    artist: 'Artist B',
    duration: Duration(seconds: 220),
  ),
  SourceTrack(
    source: 'soundcloud',
    id: 'keep-3',
    title: 'Keep Three',
    artist: 'Artist C',
    duration: Duration(seconds: 230),
  ),
];

/// Source that can start failing after the first successful page.
final class _FlakySource implements MusicSource {
  _FlakySource(this.answer);

  final List<SourceTrack> answer;
  bool failing = false;
  int queries = 0;

  @override
  Future<List<SourceTrack>> searchTracks(
    String query, {
    int limit = 25,
    int offset = 0,
    CancelToken? cancelToken,
  }) async {
    queries++;
    if (failing) throw StateError('network lost');
    return answer.skip(offset).take(limit).toList();
  }

  @override
  Future<Uri> resolveStream(TrackRef ref) async =>
      Uri.parse('https://soundcloud.example/${ref.sourceId}.mp3');
}

void main() {
  test(
    'failed loadMore keeps already generated picks and the same controller',
    () async {
      final db = AppDatabase(NativeDatabase.memory());
      addTearDown(db.close);
      final source = _FlakySource(_tracks);
      final container = ProviderContainer(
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
      addTearDown(container.dispose);

      final controller = container.read(mySpaceProvider.notifier);
      await controller.loadMore();
      final before = container.read(mySpaceProvider).tracks;
      expect(before.map((track) => track.id), ['keep-1', 'keep-2', 'keep-3']);

      source.failing = true;
      await controller.loadMore();
      final after = container.read(mySpaceProvider).tracks;
      expect(after.map((track) => track.id), before.map((track) => track.id));
      expect(
        identical(container.read(mySpaceProvider.notifier), controller),
        isTrue,
      );
    },
  );

  testWidgets(
    'switching between Search and My Space does not regenerate the wave',
    (tester) async {
      SharedPreferences.setMockInitialValues({'settings.onboardingDone': true});
      final prefs = await SharedPreferences.getInstance();
      final db = AppDatabase(NativeDatabase.memory());
      addTearDown(db.close);
      final source = _FlakySource(_tracks);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            settingsRepositoryProvider.overrideWithValue(
              SettingsRepository(prefs: prefs),
            ),
            databaseProvider.overrideWithValue(db),
            audioEngineProvider.overrideWithValue(FakeAudioEngine()),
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
          child: const SpaceSoundApp(locale: Locale('ru')),
        ),
      );
      await tester.pumpAndSettle();

      final container = ProviderScope.containerOf(
        tester.element(find.byType(SpaceSoundApp)),
      );
      if (container.read(mySpaceProvider).tracks.isEmpty) {
        await container.read(mySpaceProvider.notifier).loadMore();
        await tester.pumpAndSettle();
      }
      final before = container.read(mySpaceProvider).tracks;
      expect(before, isNotEmpty);
      final queriesBefore = source.queries;

      await tester.tap(find.text('Поиск').first);
      await tester.pumpAndSettle();
      await tester.tap(find.text('My Space').first);
      await tester.pumpAndSettle();

      final after = container.read(mySpaceProvider).tracks;
      expect(after.map((track) => track.id), before.map((track) => track.id));
      expect(source.queries, queriesBefore);
      expect(tester.takeException(), isNull);
    },
  );
}
