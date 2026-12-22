import 'dart:async';

import 'package:dio/dio.dart';
import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:spacesound/core/audio/audio_engine.dart';
import 'package:spacesound/core/audio/stream_resolution.dart';
import 'package:spacesound/core/db/app_database.dart';
import 'package:spacesound/core/i18n/generated/app_localizations.dart';
import 'package:spacesound/core/providers/audio_providers.dart';
import 'package:spacesound/core/providers/db_providers.dart';
import 'package:spacesound/core/providers/settings_providers.dart';
import 'package:spacesound/core/storage/settings_repository.dart';
import 'package:spacesound/features/my_space/presentation/cosmic_orb.dart';
import 'package:spacesound/features/my_space/presentation/my_space_controller.dart';
import 'package:spacesound/features/my_space/presentation/my_space_screen.dart';
import 'package:spacesound/features/my_space/presentation/recommendation_sources.dart';
import 'package:spacesound/features/player/playback_controller.dart';
import 'package:spacesound/features/sources/models/source_track.dart';
import 'package:spacesound/features/sources/music_source.dart';

import 'fakes.dart';

const _track = SourceTrack(
  source: 'soundcloud',
  id: 'orb-1',
  title: 'Orb Track',
  artist: 'Orb Artist',
  duration: Duration(seconds: 200),
);

final class _GatedSource implements MusicSource {
  Completer<void>? gate;
  bool available = false;
  int calls = 0;

  @override
  Future<List<SourceTrack>> searchTracks(
    String query, {
    int limit = 25,
    int offset = 0,
    CancelToken? cancelToken,
  }) async {
    calls++;
    final waiting = gate;
    if (waiting != null && !waiting.isCompleted) await waiting.future;
    if (!available) return const <SourceTrack>[];
    return const [_track];
  }

  @override
  Future<Uri> resolveStream(TrackRef ref) async =>
      Uri.parse('https://soundcloud.example/${ref.sourceId}');
}

Future<void> _pumpUntil(
  WidgetTester tester,
  bool Function() condition, {
  int attempts = 150,
}) async {
  for (var i = 0; i < attempts; i++) {
    if (condition()) return;
    await tester.pump(const Duration(milliseconds: 20));
  }
  throw StateError('condition not met');
}

void main() {
  testWidgets(
    'tap during the background load waits for it and starts the wave once',
    (tester) async {
      SharedPreferences.setMockInitialValues({'settings.onboardingDone': true});
      final prefs = await SharedPreferences.getInstance();
      final db = AppDatabase(NativeDatabase.memory());
      final engine = FakeAudioEngine();
      final source = _GatedSource();
      final container = ProviderContainer(
        overrides: [
          settingsRepositoryProvider.overrideWithValue(
            SettingsRepository(prefs: prefs),
          ),
          databaseProvider.overrideWithValue(db),
          audioEngineProvider.overrideWithValue(engine),
          recommendationSourcesProvider.overrideWith(
            (ref) async => RecommendationSources([
              RecommendationSourceEntry(
                kind: RecommendationSourceKind.soundcloud,
                source: source,
              ),
            ]),
          ),
          sourcedStreamResolverProvider.overrideWith(
            (ref) =>
                (
                  TrackRef track, {
                  Set<String> exclude = const <String>{},
                }) async => ResolvedStream(
                  uri: Uri.parse(
                    'https://soundcloud.example/${track.sourceId}',
                  ),
                  source: 'soundcloud',
                ),
          ),
          streamPrefetcherProvider.overrideWith(
            (ref) =>
                (TrackRef track) async => true,
          ),
        ],
      );
      addTearDown(() async {
        await container.read(playbackProvider.notifier).shutdown();
        container.dispose();
        await db.close();
      });

      // The screen starts the first page load by itself; hold that request.
      final gate = Completer<void>();
      source.gate = gate;
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const MaterialApp(
            locale: Locale('ru'),
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: Scaffold(body: MySpaceScreen()),
          ),
        ),
      );
      await _pumpUntil(
        tester,
        () =>
            find.byType(CosmicOrb).evaluate().isNotEmpty &&
            container.read(mySpaceProvider).loading &&
            source.calls > 0,
      );

      // Tap while loadMore() is already in flight: it must wait for the same
      // request, not drop the tap.
      await tester.tap(find.byType(CosmicOrb));
      await tester.pump();
      expect(find.byType(CircularProgressIndicator), findsOneWidget);

      // Repeated taps during the active start are ignored.
      await tester.tap(find.byType(CosmicOrb));
      await tester.pump();
      await tester.tap(find.byType(CosmicOrb));
      await tester.pump();
      expect(source.calls, 1);

      source.available = true;
      gate.complete();
      await _pumpUntil(
        tester,
        () =>
            container.read(playbackProvider).current?.id == 'orb-1' &&
            container.read(playbackProvider).playing,
      );
      expect(engine.loadAttempts.length, 1);
      expect(find.byType(CircularProgressIndicator), findsNothing);

      // After completion the planet is tappable again: pause and resume.
      await tester.tap(find.byType(CosmicOrb));
      await tester.pump();
      expect(container.read(playbackProvider).playing, isFalse);
      await tester.tap(find.byType(CosmicOrb));
      await tester.pump();
      expect(container.read(playbackProvider).playing, isTrue);
    },
  );
}
