import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:spacesound/core/db/app_database.dart';
import 'package:spacesound/core/i18n/generated/app_localizations.dart';
import 'package:spacesound/core/providers/audio_providers.dart';
import 'package:spacesound/core/providers/db_providers.dart';
import 'package:spacesound/core/providers/settings_providers.dart';
import 'package:spacesound/core/storage/settings_repository.dart';
import 'package:spacesound/features/lyrics/lrc_parser.dart';
import 'package:spacesound/features/lyrics/lyrics_cache_repository.dart';
import 'package:spacesound/features/lyrics/lyrics_panel.dart';
import 'package:spacesound/features/lyrics/lyrics_providers.dart';
import 'package:spacesound/features/player/playback_controller.dart';
import 'package:spacesound/features/sources/models/source_track.dart';

import 'fakes.dart';

const _track = SourceTrack(
  source: 'youtube',
  id: 'center1',
  title: 'Center Song',
  artist: 'Singer',
  duration: Duration(seconds: 200),
);

void main() {
  testWidgets('opening lyrics mid-track centers the active line at once', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(800, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    SharedPreferences.setMockInitialValues(<String, Object>{});
    final settings = SettingsRepository(
      prefs: await SharedPreferences.getInstance(),
    );
    final db = AppDatabase(NativeDatabase.memory());
    addTearDown(db.close);
    final cache = LyricsCacheRepository(db);
    await cache.write(
      _track.source,
      _track.id,
      Lyrics(
        lines: LrcParser.parse(
          [
            for (var i = 0; i < 12; i++)
              '[00:${(i * 5).toString().padLeft(2, '0')}.00]Line ${i + 1}',
          ].join('\n'),
        ),
      ),
    );
    final engine = FakeAudioEngine();
    final container = ProviderContainer(
      overrides: [
        audioEngineProvider.overrideWithValue(engine),
        databaseProvider.overrideWithValue(db),
        settingsRepositoryProvider.overrideWithValue(settings),
      ],
    );
    addTearDown(container.dispose);
    addTearDown(container.read(playbackProvider.notifier).shutdown);

    await container.read(playbackProvider.notifier).playAll([_track]);
    // Mid-track: line 10 (45 s) is active.
    await container
        .read(playbackProvider.notifier)
        .seek(const Duration(seconds: 46));

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(
          locale: Locale('en'),
          supportedLocales: AppLocalizations.supportedLocales,
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          home: Scaffold(
            body: SizedBox(
              width: 800,
              height: 900,
              child: LyricsPanel(track: _track, fullscreen: true),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final active = find.text('Line 10');
    expect(active, findsOneWidget);
    final activeCenter = tester.getCenter(active).dy;
    final listCenter = tester.getCenter(find.byType(ListView)).dy;
    expect((activeCenter - listCenter).abs(), lessThan(24));
    expect(tester.takeException(), isNull);
  });

  test('lyrics offset is shared by every panel of the same track', () async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final settings = SettingsRepository(
      prefs: await SharedPreferences.getInstance(),
    );
    final db = AppDatabase(NativeDatabase.memory());
    addTearDown(db.close);
    final container = ProviderContainer(
      overrides: [
        databaseProvider.overrideWithValue(db),
        settingsRepositoryProvider.overrideWithValue(settings),
      ],
    );
    addTearDown(container.dispose);

    final key = (title: _track.title, artist: _track.artist);
    expect(container.read(lyricsOffsetProvider(key)), 0.0);
    await container.read(lyricsOffsetProvider(key).notifier).adjust(2.5);
    expect(container.read(lyricsOffsetProvider(key)), 2.5);
    // The value is persisted for the next open and for any other view.
    final reader = ProviderContainer(
      overrides: [
        databaseProvider.overrideWithValue(db),
        settingsRepositoryProvider.overrideWithValue(settings),
      ],
    );
    addTearDown(reader.dispose);
    expect(reader.read(lyricsOffsetProvider(key)), 2.5);
  });
}
