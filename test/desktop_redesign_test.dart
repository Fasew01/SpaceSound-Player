import 'package:drift/native.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:spacesound/app.dart';
import 'package:spacesound/core/db/app_database.dart';
import 'package:spacesound/core/i18n/generated/app_localizations.dart';
import 'package:spacesound/core/providers/audio_providers.dart';
import 'package:spacesound/core/providers/db_providers.dart';
import 'package:spacesound/core/providers/network_providers.dart';
import 'package:spacesound/core/providers/settings_providers.dart';
import 'package:spacesound/core/storage/settings_repository.dart';
import 'package:spacesound/core/theme/app_theme.dart';
import 'package:spacesound/features/my_space/presentation/cosmic_orb.dart';
import 'package:spacesound/features/my_space/presentation/recommendation_sources.dart';
import 'package:spacesound/features/player/playback_controller.dart';
import 'package:spacesound/features/player/presentation/mini_player.dart';
import 'package:spacesound/features/sources/models/source_track.dart';
import 'package:spacesound/shared/widgets/cover_art.dart';
import 'package:spacesound/shared/widgets/window_title_bar.dart';

import 'fakes.dart';

Future<void> _pumpApp(WidgetTester tester) async {
  SharedPreferences.setMockInitialValues({'settings.onboardingDone': true});
  final prefs = await SharedPreferences.getInstance();
  final database = AppDatabase(NativeDatabase.memory());
  addTearDown(database.close);

  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        settingsRepositoryProvider.overrideWithValue(
          SettingsRepository(prefs: prefs),
        ),
        databaseProvider.overrideWithValue(database),
        soundCloudSourceProvider.overrideWith(
          (ref) async => FakeMusicSource(const []),
        ),
        recommendationSourcesProvider.overrideWith(
          (ref) async => RecommendationSources([
            RecommendationSourceEntry(
              kind: RecommendationSourceKind.soundcloud,
              source: FakeMusicSource(const []),
            ),
          ]),
        ),
      ],
      child: const SpaceSoundApp(locale: Locale('ru')),
    ),
  );
  await tester.pumpAndSettle();
}

const _track = SourceTrack(
  source: 'youtube',
  id: 'wide-1',
  title: 'Wide Track',
  artist: 'Wide Artist',
  duration: Duration(seconds: 200),
);

Future<ProviderContainer> _setupMini(WidgetTester tester) async {
  SharedPreferences.setMockInitialValues({});
  final prefs = await SharedPreferences.getInstance();
  final db = AppDatabase(NativeDatabase.memory());
  final container = ProviderContainer(
    overrides: [
      settingsRepositoryProvider.overrideWithValue(
        SettingsRepository(prefs: prefs),
      ),
      databaseProvider.overrideWithValue(db),
      audioEngineProvider.overrideWithValue(FakeAudioEngine()),
    ],
  );
  addTearDown(() async {
    container.dispose();
    await db.close();
  });
  await container.read(playbackProvider.notifier).playAll(const [_track]);
  return container;
}

Widget _miniPlayer(ProviderContainer container) {
  return UncontrolledProviderScope(
    container: container,
    child: const MaterialApp(
      locale: Locale('ru'),
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: Scaffold(
        body: Align(alignment: Alignment.bottomCenter, child: MiniPlayer()),
      ),
    ),
  );
}

void main() {
  testWidgets('desktop My Space fits orb, controls and quick access on 1080p', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1920, 1080);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await _pumpApp(tester);

    expect(find.byType(CosmicOrb), findsOneWidget);
    expect(find.byIcon(Icons.tune), findsOneWidget);
    expect(find.byKey(const ValueKey('my_space_launch')), findsNothing);
    expect(find.byKey(const ValueKey('my_space_tune')), findsOneWidget);
    expect(find.byKey(const ValueKey('my_space_queue')), findsOneWidget);
    expect(find.text('Мне нравится'), findsOneWidget);
    expect(find.text('Последние треки'), findsOneWidget);
    expect(find.text('Закрепить плейлист'), findsOneWidget);
    expect(find.byType(SingleChildScrollView), findsNothing);

    final tuneRect = tester.getRect(
      find.byKey(const ValueKey('my_space_tune')),
    );
    final cardsRect = tester.getRect(find.text('Мне нравится'));
    expect(tuneRect.bottom, lessThanOrEqualTo(1080));
    expect(cardsRect.bottom, lessThanOrEqualTo(1080));
    expect(tester.takeException(), isNull);
  });

  testWidgets('narrow My Space scrolls without overflow', (tester) async {
    tester.view.physicalSize = const Size(320, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await _pumpApp(tester);

    expect(find.byType(CosmicOrb), findsOneWidget);
    expect(find.byIcon(Icons.tune), findsOneWidget);
    expect(find.byType(SingleChildScrollView), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('custom title bar draws quiet hover-highlighted window buttons', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.dark(),
        home: const Scaffold(
          body: Column(
            children: [
              WindowTitleBar(),
              Expanded(child: SizedBox()),
            ],
          ),
        ),
      ),
    );

    expect(find.byKey(const ValueKey('window_minimize')), findsOneWidget);
    expect(find.byKey(const ValueKey('window_maximize')), findsOneWidget);
    expect(find.byKey(const ValueKey('window_close')), findsOneWidget);

    final minimize = find.byKey(const ValueKey('window_minimize'));
    final container = find.descendant(
      of: minimize,
      matching: find.byType(AnimatedContainer),
    );
    Color? buttonColor() =>
        (tester.widget<AnimatedContainer>(container).decoration
                as BoxDecoration?)
            ?.color;
    final idleColor = buttonColor();

    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: Offset.zero);
    addTearDown(mouse.removePointer);
    await mouse.moveTo(tester.getCenter(minimize));
    await tester.pumpAndSettle();

    final hoverColor = buttonColor();
    expect(hoverColor, isNot(idleColor));
    expect(tester.takeException(), isNull);
  });

  testWidgets('app chrome flag adds the custom title bar to the app', (
    tester,
  ) async {
    AppWindowChrome.enabled = true;
    addTearDown(() => AppWindowChrome.enabled = false);

    await _pumpApp(tester);

    expect(find.byType(WindowTitleBar), findsOneWidget);
    expect(find.byKey(const ValueKey('window_close')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('wide mini player centers transport and shows queue and seek', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1440, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final container = await _setupMini(tester);
    await tester.pumpWidget(_miniPlayer(container));
    await tester.pump();

    expect(find.byKey(const ValueKey('mini_play_button')), findsOneWidget);
    expect(find.byIcon(Icons.shuffle_rounded), findsOneWidget);
    expect(find.byIcon(Icons.repeat_rounded), findsOneWidget);
    expect(find.byIcon(Icons.queue_music_rounded), findsOneWidget);
    expect(find.byIcon(Icons.playlist_add_rounded), findsOneWidget);
    expect(find.byIcon(Icons.thumb_down_outlined), findsOneWidget);
    expect(find.byIcon(Icons.favorite_border_rounded), findsOneWidget);

    final coverRect = tester.getRect(find.byType(CoverArt));
    final playRect = tester.getRect(
      find.byKey(const ValueKey('mini_play_button')),
    );
    final queueRect = tester.getRect(find.byIcon(Icons.queue_music_rounded));
    final barRect = tester.getRect(
      find.byKey(const ValueKey('mini_progress_bar')),
    );

    expect(coverRect.width, greaterThanOrEqualTo(60));
    expect(playRect.width, greaterThanOrEqualTo(54));
    expect(coverRect.right, lessThan(playRect.left));
    expect(playRect.right, lessThan(queueRect.left));
    expect(barRect.top, lessThan(coverRect.top));
    expect(barRect.width, closeTo(1440, 1));
    expect((playRect.center.dx - 720).abs(), lessThan(2));
    expect(tester.takeException(), isNull);
  });
}
