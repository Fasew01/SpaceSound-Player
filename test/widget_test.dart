import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:spacesound/app.dart';
import 'package:spacesound/core/db/app_database.dart';
import 'package:spacesound/core/providers/db_providers.dart';
import 'package:spacesound/core/providers/settings_providers.dart';
import 'package:spacesound/core/storage/settings_repository.dart';

Future<void> _pumpApp(
  WidgetTester tester, {
  Locale? locale = const Locale('ru'),
}) async {
  SharedPreferences.setMockInitialValues({});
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
    expect(find.text('Мой космос'), findsNWidgets(2));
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

    await tester.tap(find.byType(Switch));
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
}

ThemeData _theme(WidgetTester tester) =>
    tester.widget<MaterialApp>(find.byType(MaterialApp)).theme!;
