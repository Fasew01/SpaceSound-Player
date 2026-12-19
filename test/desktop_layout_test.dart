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
import 'package:spacesound/features/lyrics/lyrics_providers.dart';
import 'package:spacesound/features/lyrics/lyrics_source.dart';
import 'package:spacesound/features/my_space/presentation/cosmic_orb.dart';
import 'package:spacesound/features/my_space/presentation/recommendation_sources.dart';
import 'package:spacesound/features/player/playback_controller.dart';
import 'package:spacesound/features/player/presentation/player_screen.dart';
import 'package:spacesound/features/sources/models/source_track.dart';
import 'package:spacesound/shared/widgets/cover_art.dart';

import 'fakes.dart';

const _sizes = <Size>[
  Size(1024, 680),
  Size(1920, 1080),
  Size(2560, 1440),
  Size(3440, 1440),
];

const _tracks = <SourceTrack>[
  SourceTrack(
    source: 'soundcloud',
    id: 'desk-1',
    title: 'Desktop Track One',
    artist: 'Artist One',
    duration: Duration(seconds: 210),
  ),
  SourceTrack(
    source: 'soundcloud',
    id: 'desk-2',
    title: 'Desktop Track Two',
    artist: 'Artist Two',
    duration: Duration(seconds: 220),
  ),
  SourceTrack(
    source: 'soundcloud',
    id: 'desk-3',
    title: 'Desktop Track Three',
    artist: 'Artist Three',
    duration: Duration(seconds: 230),
  ),
];

void _setSize(WidgetTester tester, Size size) {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
}

Future<void> _pumpApp(WidgetTester tester) async {
  SharedPreferences.setMockInitialValues({'settings.onboardingDone': true});
  final prefs = await SharedPreferences.getInstance();
  final database = AppDatabase(NativeDatabase.memory());
  addTearDown(database.close);
  final source = FakeMusicSource(_tracks);

  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        settingsRepositoryProvider.overrideWithValue(
          SettingsRepository(prefs: prefs),
        ),
        databaseProvider.overrideWithValue(database),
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
}

Future<ProviderContainer> _setupPlayer(WidgetTester tester) async {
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
  await container.read(playbackProvider.notifier).playAll([_tracks.first]);
  return container;
}

void main() {
  for (final size in _sizes) {
    testWidgets(
      'desktop ${size.width.toInt()}x${size.height.toInt()} My Space, '
      'Search and Settings fit without overflow',
      (tester) async {
        _setSize(tester, size);
        await _pumpApp(tester);

        expect(tester.takeException(), isNull, reason: 'initial $size');
        expect(find.byType(CosmicOrb), findsOneWidget);

        // Quick access cards are all on one row and stay inside the window.
        for (final label in const [
          'Мне нравится',
          'Последние треки',
          'Закрепить плейлист',
        ]) {
          final rect = tester.getRect(find.text(label).first);
          expect(rect.left, greaterThanOrEqualTo(0), reason: '$label $size');
          expect(
            rect.right,
            lessThanOrEqualTo(size.width),
            reason: '$label $size',
          );
          expect(
            rect.bottom,
            lessThanOrEqualTo(size.height),
            reason: '$label $size',
          );
        }
        final likes = tester.getRect(find.text('Мне нравится').first);
        final pin = tester.getRect(find.text('Закрепить плейлист').first);
        expect((likes.center.dy - pin.center.dy).abs(), lessThan(80));

        await tester.tap(find.text('Поиск').first);
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull, reason: 'search $size');
        expect(find.text('Трек, артист или альбом'), findsOneWidget);

        await tester.tap(find.text('Настройки').first);
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull, reason: 'settings $size');
        expect(find.text('OLED-чёрный'), findsOneWidget);
      },
    );

    testWidgets(
      'desktop ${size.width.toInt()}x${size.height.toInt()} player keeps '
      'content inside the window',
      (tester) async {
        _setSize(tester, size);
        final container = await _setupPlayer(tester);
        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: const MaterialApp(
              locale: Locale('ru'),
              localizationsDelegates: AppLocalizations.localizationsDelegates,
              supportedLocales: AppLocalizations.supportedLocales,
              home: PlayerScreen(),
            ),
          ),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 500));
        expect(tester.takeException(), isNull, reason: 'player $size');

        expect(find.text('Desktop Track One'), findsOneWidget);
        final cover = tester.getRect(find.byType(CoverArt).first);
        expect(cover.left, greaterThanOrEqualTo(0), reason: 'cover $size');
        expect(
          cover.right,
          lessThanOrEqualTo(size.width),
          reason: 'cover $size',
        );
        expect(
          cover.bottom,
          lessThanOrEqualTo(size.height),
          reason: 'cover $size',
        );
        expect(cover.width, closeTo(cover.height, 2));

        // Wide player content is capped at 1760 logical pixels on large
        // monitors instead of stretching across the whole 4K/ultrawide window.
        final capped = find.byWidgetPredicate(
          (widget) =>
              widget is ConstrainedBox && widget.constraints.maxWidth == 1760,
        );
        expect(capped, findsWidgets);
        final width = tester.getSize(capped.first).width;
        expect(width, lessThanOrEqualTo(1760));
        if (size.width >= 1920) {
          expect(width, lessThanOrEqualTo(size.width - 160));
        }
      },
    );
  }
}
