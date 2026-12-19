import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:spacesound/app.dart';
import 'package:spacesound/core/db/app_database.dart';
import 'package:spacesound/core/providers/audio_providers.dart';
import 'package:spacesound/core/providers/db_providers.dart';
import 'package:spacesound/core/providers/network_providers.dart';
import 'package:spacesound/core/providers/settings_providers.dart';
import 'package:spacesound/core/storage/settings_repository.dart';
import 'package:spacesound/features/my_space/presentation/recommendation_sources.dart';
import 'package:spacesound/features/player/playback_controller.dart';
import 'package:spacesound/features/player/presentation/mini_player.dart';
import 'package:spacesound/features/search/presentation/search_screen.dart';
import 'package:spacesound/features/sources/models/source_track.dart';

import 'fakes.dart';

const _track = SourceTrack(
  source: 'soundcloud',
  id: '42',
  title: 'Get Lucky',
  artist: 'Daft Punk',
);

void main() {
  testWidgets('MiniPlayer is shown on Search with bottom list padding', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(800, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    SharedPreferences.setMockInitialValues({'settings.onboardingDone': true});
    final prefs = await SharedPreferences.getInstance();
    final db = AppDatabase(NativeDatabase.memory());
    addTearDown(db.close);
    final engine = FakeAudioEngine();
    final source = FakeMusicSource(const [_track]);
    final container = ProviderContainer(
      overrides: [
        settingsRepositoryProvider.overrideWithValue(
          SettingsRepository(prefs: prefs),
        ),
        databaseProvider.overrideWithValue(db),
        audioEngineProvider.overrideWithValue(engine),
        soundCloudSourceProvider.overrideWith((ref) async => source),
        searchYoutubeSourceProvider.overrideWithValue(
          FakeMusicSource(const []),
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
    addTearDown(() async {
      await container.read(playbackProvider.notifier).shutdown();
      container.dispose();
    });

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const SpaceSoundApp(locale: Locale('en')),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('Search'));
    await tester.pumpAndSettle();

    // Start playback while on Search; My Space animations stay off-screen.
    await container.read(playbackProvider.notifier).playAll([_track]);
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pump(const Duration(milliseconds: 500));

    // Global MiniPlayer is visible on the Search tab.
    expect(find.byType(MiniPlayer), findsOneWidget);
    expect(find.byKey(const ValueKey('mini_open_player')), findsOneWidget);

    // Search results have extra bottom padding so the bar never covers them.
    await tester.enterText(find.byType(TextField), 'Daft');
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump(const Duration(milliseconds: 300));
    // One in the MiniPlayer and one in the search results.
    expect(find.text('Get Lucky'), findsNWidgets(2));

    final lists = tester
        .widgetList<ListView>(
          find.descendant(
            of: find.byType(SearchScreen),
            matching: find.byType(ListView),
          ),
        )
        .where((list) => list.scrollDirection == Axis.vertical)
        .toList();
    expect(lists, isNotEmpty);
    final padding = lists.first.padding as EdgeInsets?;
    expect(padding, isNotNull);
    expect(padding!.bottom, greaterThanOrEqualTo(76));
  });
}
