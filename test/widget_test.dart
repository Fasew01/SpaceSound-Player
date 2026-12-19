import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:spacesound/app.dart';
import 'package:spacesound/core/db/app_database.dart';
import 'package:spacesound/core/providers/db_providers.dart';
import 'package:spacesound/core/providers/settings_providers.dart';
import 'package:spacesound/core/providers/audio_providers.dart';
import 'package:spacesound/core/providers/network_providers.dart';
import 'package:spacesound/core/storage/settings_repository.dart';
import 'package:spacesound/features/my_space/presentation/recommendation_sources.dart';
import 'package:spacesound/features/sources/models/source_track.dart';
import 'package:spacesound/features/sources/music_source.dart';

import 'fakes.dart';

Future<void> _pumpApp(
  WidgetTester tester, {
  Locale? locale = const Locale('ru'),
  List<Object> overrides = const [],
  MusicSource? source,
}) async {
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
          (ref) async => source ?? FakeMusicSource(const []),
        ),
        recommendationSourcesProvider.overrideWith(
          (ref) async => RecommendationSources([
            RecommendationSourceEntry(
              kind: RecommendationSourceKind.soundcloud,
              source: source ?? FakeMusicSource(const []),
            ),
          ]),
        ),
        ...overrides.cast(),
      ],
      child: SpaceSoundApp(locale: locale),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('shows the four tabs and starts on My Space', (tester) async {
    await _pumpApp(tester);

    expect(find.byType(NavigationBar), findsOneWidget);
    expect(find.text('My Space'), findsNWidgets(2));
    expect(find.text('Поиск'), findsOneWidget);
    expect(find.text('Медиатека'), findsOneWidget);
    expect(find.text('Настройки'), findsOneWidget);
    expect(find.text('Пока пусто'), findsOneWidget);
  });

  testWidgets('switches to Search and then to Settings', (tester) async {
    await _pumpApp(tester);

    await tester.tap(find.text('Поиск'));
    await tester.pumpAndSettle();
    expect(find.text('Трек, артист или альбом'), findsOneWidget);

    await tester.tap(find.text('Настройки'));
    await tester.pumpAndSettle();
    expect(find.text('OLED-чёрный'), findsOneWidget);
  });

  testWidgets('OLED switch repaints the app in pure black', (tester) async {
    await _pumpApp(tester);
    await tester.tap(find.text('Настройки'));
    await tester.pumpAndSettle();

    expect(_theme(tester).scaffoldBackgroundColor, const Color(0xFF0B0E17));

    await tester.tap(find.byType(Switch).first);
    await tester.pumpAndSettle();

    expect(_theme(tester).scaffoldBackgroundColor, Colors.black);
  });

  testWidgets('language switch changes the UI language', (tester) async {
    // The test host reports en-US, so the app starts in English.
    await _pumpApp(tester, locale: null);
    await tester.tap(find.text('Settings'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Русский'));
    await tester.pumpAndSettle();

    expect(find.text('Настройки'), findsWidgets);
    expect(find.text('Поиск'), findsOneWidget);
  });

  testWidgets('search shows results and opens the player', (tester) async {
    final engine = FakeAudioEngine();
    final source = FakeMusicSource(const [
      SourceTrack(
        source: 'soundcloud',
        id: '42',
        title: 'Get Lucky',
        artist: 'Daft Punk',
      ),
    ]);
    await _pumpApp(
      tester,
      source: source,
      overrides: [audioEngineProvider.overrideWithValue(engine)],
    );

    await tester.tap(find.text('Поиск'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'Daft');
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pumpAndSettle();

    expect(find.text('Get Lucky'), findsOneWidget);

    await tester.tap(find.text('Get Lucky'));
    await tester.pumpAndSettle();

    expect(find.text('Сейчас играет'), findsOneWidget);
    expect(engine.loaded.single.sourceId, '42');
  });

  testWidgets('reset button stays visible during rapid filter taps', (
    tester,
  ) async {
    await _pumpApp(tester);
    await tester.tap(find.byIcon(Icons.tune));
    await tester.pumpAndSettle();

    const resetKey = ValueKey('my_space_reset_button');
    Visibility resetVisibility() => tester.widget<Visibility>(
      find
          .ancestor(of: find.byKey(resetKey), matching: find.byType(Visibility))
          .first,
    );
    expect(find.byKey(resetKey), findsOneWidget);
    expect(resetVisibility().visible, isFalse);

    for (final label in const [
      'Энергия',
      'Спокойно',
      'С вокалом',
      'Ремиксы',
      'Русский',
      'Иностранный',
      'Любимое',
      'Новое',
    ]) {
      await tester.ensureVisible(find.text(label));
      await tester.tap(find.text(label));
      await tester.pump(const Duration(milliseconds: 30));
      expect(resetVisibility().visible, isTrue);
    }

    await tester.ensureVisible(find.byKey(resetKey));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(resetKey));
    await tester.pump();
    expect(resetVisibility().visible, isFalse);
    await tester.pumpAndSettle();
  });

  testWidgets('library tab shows the tile grid', (tester) async {
    await _pumpApp(tester);

    await tester.tap(find.text('Медиатека'));
    await tester.pumpAndSettle();

    expect(find.text('Мне нравится'), findsOneWidget);
    expect(find.text('История'), findsOneWidget);
    expect(find.text('+ Создать плейлист'), findsOneWidget);
  });

  testWidgets('a new playlist appears in the library grid at once', (
    tester,
  ) async {
    await _pumpApp(tester);
    await tester.tap(find.text('Медиатека'));
    await tester.pumpAndSettle();

    expect(find.text('Мои треки'), findsNothing);
    await tester.tap(find.text('+ Создать плейлист'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'Мои треки');
    await tester.tap(find.text('Создать'));
    await tester.pumpAndSettle();

    expect(find.text('Мои треки'), findsOneWidget);
  });

  testWidgets('delete playlist dialog shows the Delete action', (tester) async {
    await _pumpApp(tester);
    await tester.tap(find.text('Медиатека'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('+ Создать плейлист'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'Удалить меня');
    await tester.tap(find.text('Создать'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Удалить меня'));
    await tester.pumpAndSettle();
    await tester.tap(find.byIcon(Icons.delete));
    await tester.pumpAndSettle();

    expect(find.text('Удалить'), findsOneWidget);
    expect(find.text('Создать'), findsNothing);

    await tester.tap(find.text('Удалить'));
    await tester.pumpAndSettle();
    expect(find.text('Удалить меня'), findsNothing);
  });
}

ThemeData _theme(WidgetTester tester) =>
    tester.widget<MaterialApp>(find.byType(MaterialApp)).theme!;
