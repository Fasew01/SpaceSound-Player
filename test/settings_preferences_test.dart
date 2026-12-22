import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:spacesound/core/db/app_database.dart';
import 'package:spacesound/core/db/library_repository.dart';
import 'package:spacesound/core/i18n/generated/app_localizations.dart';
import 'package:spacesound/core/providers/audio_providers.dart';
import 'package:spacesound/core/providers/db_providers.dart';
import 'package:spacesound/core/providers/settings_providers.dart';
import 'package:spacesound/core/storage/settings_repository.dart';
import 'package:spacesound/features/settings/presentation/settings_screen.dart';
import 'package:spacesound/features/sources/models/source_track.dart';

import 'fakes.dart';

const _disliked = SourceTrack(
  source: 'youtube',
  id: 'bad-1',
  title: 'Bad Song',
  artist: 'Bad Artist',
  duration: Duration(seconds: 200),
);

void main() {
  testWidgets('Preferences lists liked artists and dislikes and removes them', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1000, 1200);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final db = AppDatabase(NativeDatabase.memory());
    addTearDown(db.close);
    await LikedArtistsRepository(db).toggle('Daft Punk');
    await DislikedArtistsRepository(db).toggle('Bad Artist');
    await DislikesRepository(db).add(_disliked);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          settingsRepositoryProvider.overrideWithValue(
            SettingsRepository(prefs: prefs),
          ),
          databaseProvider.overrideWithValue(db),
          audioEngineProvider.overrideWithValue(FakeAudioEngine()),
        ],
        child: const MaterialApp(
          locale: Locale('ru'),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(body: SettingsScreen()),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);

    expect(find.text('Daft Punk'), findsOneWidget);
    expect(
      find.byKey(const ValueKey('liked_artist_daft punk')),
      findsOneWidget,
    );

    await tester.tap(
      find.descendant(
        of: find.byKey(const ValueKey('liked_artist_daft punk')),
        matching: find.byIcon(Icons.close_rounded),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('liked_artist_daft punk')), findsNothing);
    expect(await LikedArtistsRepository(db).all(), isEmpty);

    // Open the dislikes tab by tapping its segment label with the count.
    await tester.tap(
      find
          .descendant(
            of: find.byType(SegmentedButton<bool>),
            matching: find.textContaining('(2)'),
          )
          .first,
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);

    expect(
      find.byKey(const ValueKey('disliked_track_youtube_bad-1')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('disliked_artist_bad artist')),
      findsOneWidget,
    );

    await tester.tap(
      find.descendant(
        of: find.byKey(const ValueKey('disliked_track_youtube_bad-1')),
        matching: find.byIcon(Icons.close_rounded),
      ),
    );
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('disliked_track_youtube_bad-1')),
      findsNothing,
    );
    expect(await DislikesRepository(db).all(), isEmpty);

    await tester.tap(
      find.descendant(
        of: find.byKey(const ValueKey('disliked_artist_bad artist')),
        matching: find.byIcon(Icons.close_rounded),
      ),
    );
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('disliked_artist_bad artist')),
      findsNothing,
    );
    expect(await DislikedArtistsRepository(db).all(), isEmpty);
  });

  testWidgets('UI scale selector updates and persists the setting', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final db = AppDatabase(NativeDatabase.memory());
    addTearDown(db.close);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          settingsRepositoryProvider.overrideWithValue(
            SettingsRepository(prefs: prefs),
          ),
          databaseProvider.overrideWithValue(db),
          audioEngineProvider.overrideWithValue(FakeAudioEngine()),
        ],
        child: const MaterialApp(
          locale: Locale('ru'),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(body: SettingsScreen()),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final selector = find.byKey(const ValueKey('settings_ui_scale'));
    expect(selector, findsOneWidget);
    await tester.tap(
      find.descendant(of: selector, matching: find.text('115%')),
    );
    await tester.pumpAndSettle();

    expect(prefs.getString('settings.uiScale'), AppUiScale.percent115.name);
  });
}
