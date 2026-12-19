import 'package:drift/native.dart';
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
import 'package:spacesound/features/lyrics/lyrics_panel.dart';
import 'package:spacesound/features/lyrics/lyrics_providers.dart';
import 'package:spacesound/features/lyrics/lyrics_source.dart';
import 'package:spacesound/features/my_space/presentation/recommendation_sources.dart';
import 'package:spacesound/features/player/playback_controller.dart';
import 'package:spacesound/features/player/presentation/mini_player.dart';
import 'package:spacesound/features/player/presentation/player_screen.dart';
import 'package:spacesound/features/sources/models/source_track.dart';
import 'package:spacesound/shared/widgets/cover_art.dart';

import 'fakes.dart';

const _track = SourceTrack(
  source: 'soundcloud',
  id: 'narrow-1',
  title: 'Очень длинное название трека для проверки узкого экрана',
  artist: 'Исполнитель с довольно длинным именем',
  duration: Duration(seconds: 248),
);

Future<ProviderContainer> _setup(WidgetTester tester) async {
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
      lyricsCascadeProvider.overrideWithValue(const LyricsCascade([])),
    ],
  );
  addTearDown(() async {
    container.dispose();
    await db.close();
  });
  await container.read(playbackProvider.notifier).playAll(const [_track]);
  return container;
}

Widget _wrap(
  ProviderContainer container,
  Widget home, {
  Locale locale = const Locale('ru'),
}) {
  return UncontrolledProviderScope(
    container: container,
    child: MaterialApp(
      locale: locale,
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: home,
    ),
  );
}

void _setSize(WidgetTester tester, Size size) {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
}

void main() {
  testWidgets('player fits narrow phones without overflow', (tester) async {
    final container = await _setup(tester);
    for (final size in const [Size(320, 640), Size(360, 740), Size(412, 915)]) {
      _setSize(tester, size);
      await tester.pumpWidget(_wrap(container, const PlayerScreen()));
      // The long title uses a looping marquee, so pump fixed frames instead
      // of waiting for all animations to stop.
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 800));
      expect(tester.takeException(), isNull, reason: 'size $size');

      // Header label is strictly centered in the header row.
      final label = tester.getRect(find.text('Сейчас играет'));
      expect(label.center.dx, closeTo(size.width / 2, 1.0));

      // Cover stays square and takes the freed vertical space.
      final cover = tester.getRect(find.byType(CoverArt));
      expect(cover.width, closeTo(cover.height, 1.0));
      expect(cover.width, greaterThan(120));
      if (size.height >= 700) {
        expect(cover.width, greaterThan(180));
      }

      // Three-line lyrics preview is a fixed compact block.
      final preview = tester.getRect(
        find.byWidgetPredicate(
          (widget) => widget is LyricsPanel && widget.preview,
        ),
      );
      expect(preview.height, closeTo(172, 1.0));
    }
  });

  testWidgets('Android mini player buttons stay large and fit 320 dp', (
    tester,
  ) async {
    final container = await _setup(tester);
    for (final size in const [Size(320, 640), Size(360, 740), Size(412, 915)]) {
      _setSize(tester, size);
      await tester.pumpWidget(
        _wrap(
          container,
          const Scaffold(
            body: Align(
              alignment: Alignment.bottomCenter,
              child: MiniPlayer(android: true),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull, reason: 'size $size');
      expect(find.byIcon(Icons.skip_previous_rounded), findsOneWidget);
      expect(find.byIcon(Icons.skip_next_rounded), findsOneWidget);
      expect(find.byIcon(Icons.favorite_border_rounded), findsOneWidget);
      expect(find.byIcon(Icons.thumb_down_outlined), findsOneWidget);

      Rect buttonRect(IconData icon) => tester.getRect(
        find.ancestor(of: find.byIcon(icon), matching: find.byType(IconButton)),
      );
      final previous = buttonRect(Icons.skip_previous_rounded);
      final next = buttonRect(Icons.skip_next_rounded);
      final like = buttonRect(Icons.favorite_border_rounded);
      expect(previous.width, greaterThanOrEqualTo(44));
      expect(previous.height, greaterThanOrEqualTo(44));
      expect(next.width, greaterThanOrEqualTo(44));
      expect(next.height, greaterThanOrEqualTo(44));
      expect(like.width, greaterThanOrEqualTo(38));
      expect(like.height, greaterThanOrEqualTo(38));
    }
  });

  testWidgets('fullscreen lyrics uses large 48 dp controls on a narrow phone', (
    tester,
  ) async {
    final container = await _setup(tester);
    for (final size in const [Size(320, 640), Size(360, 740)]) {
      _setSize(tester, size);
      await tester.pumpWidget(
        _wrap(container, const Scaffold(body: FullscreenLyrics())),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull, reason: 'size $size');

      Rect buttonRect(IconData icon) => tester.getRect(
        find
            .ancestor(of: find.byIcon(icon), matching: find.byType(IconButton))
            .first,
      );
      final playing = container.read(playbackProvider).playing;
      final icons = [
        Icons.skip_previous_rounded,
        playing ? Icons.pause_rounded : Icons.play_arrow_rounded,
        Icons.skip_next_rounded,
      ];
      for (final icon in icons) {
        final rect = buttonRect(icon);
        expect(rect.width, greaterThanOrEqualTo(48), reason: '$icon $size');
        expect(rect.height, greaterThanOrEqualTo(48), reason: '$icon $size');
      }
    }
  });

  testWidgets('My Space and Settings fit narrow phones in Russian', (
    tester,
  ) async {
    for (final size in const [Size(320, 568), Size(360, 640), Size(412, 915)]) {
      _setSize(tester, size);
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
            audioEngineProvider.overrideWithValue(FakeAudioEngine()),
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
      expect(tester.takeException(), isNull, reason: 'My Space $size');
      expect(find.text('Настроить поток'), findsOneWidget);
      expect(find.text('Настроить волну'), findsNothing);

      await tester.tap(find.text('Настройки'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull, reason: 'Settings $size');
      expect(find.text('OLED-чёрный'), findsOneWidget);

      // Return to My Space so the next screen size starts from the tab.
      await tester.tap(find.text('My Space').last);
      await tester.pumpAndSettle();
    }
  });
}
