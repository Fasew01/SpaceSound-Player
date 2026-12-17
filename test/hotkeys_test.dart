import 'package:drift/native.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:spacesound/app.dart';
import 'package:spacesound/core/db/app_database.dart';
import 'package:spacesound/core/db/library_repository.dart';
import 'package:spacesound/core/providers/audio_providers.dart';
import 'package:spacesound/core/providers/db_providers.dart';
import 'package:spacesound/core/providers/network_providers.dart';
import 'package:spacesound/core/providers/settings_providers.dart';
import 'package:spacesound/core/storage/settings_repository.dart';
import 'package:spacesound/features/my_space/presentation/recommendation_sources.dart';
import 'package:spacesound/features/player/playback_controller.dart';
import 'package:spacesound/features/player/presentation/player_shortcuts.dart';
import 'package:spacesound/features/search/presentation/search_providers.dart';
import 'package:spacesound/features/sources/models/source_track.dart';

import 'fakes.dart';

const _tracks = [
  SourceTrack(
    source: 'soundcloud',
    id: '1',
    title: 'Track One',
    artist: 'Artist A',
    duration: Duration(seconds: 200),
  ),
  SourceTrack(
    source: 'soundcloud',
    id: '2',
    title: 'Track Two',
    artist: 'Artist B',
    duration: Duration(seconds: 210),
  ),
];

Future<ProviderContainer> _pumpApp(WidgetTester tester) async {
  SharedPreferences.setMockInitialValues({'settings.onboardingDone': true});
  final prefs = await SharedPreferences.getInstance();
  final db = AppDatabase(NativeDatabase.memory());
  final engine = FakeAudioEngine();
  final source = FakeMusicSource(_tracks);
  final container = ProviderContainer(
    overrides: [
      settingsRepositoryProvider.overrideWithValue(
        SettingsRepository(prefs: prefs),
      ),
      databaseProvider.overrideWithValue(db),
      audioEngineProvider.overrideWithValue(engine),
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
  addTearDown(() async {
    container.dispose();
    await db.close();
  });
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: const SpaceSoundApp(locale: Locale('ru')),
    ),
  );
  await tester.pumpAndSettle();
  return container;
}

Future<void> _startPlaying(WidgetTester tester) async {
  await tester.tap(find.text('Поиск'));
  await tester.pumpAndSettle();
  await tester.enterText(find.byType(TextField), 'track');
  await tester.pump(const Duration(milliseconds: 400));
  await tester.pumpAndSettle();
  await tester.tap(find.text('Track One'));
  await tester.pumpAndSettle();
}

Future<void> _press(WidgetTester tester, LogicalKeyboardKey key) async {
  await tester.sendKeyDownEvent(key);
  await tester.sendKeyUpEvent(key);
  await tester.pump();
}

void main() {
  testWidgets('Windows hotkeys control playback, volume, seek, like, dislike', (
    tester,
  ) async {
    final container = await _pumpApp(tester);
    await _startPlaying(tester);
    final engine = container.read(audioEngineProvider) as FakeAudioEngine;
    final prefs = await SharedPreferences.getInstance();
    expect(container.read(playbackProvider).playing, isTrue);

    // Space: play / pause.
    await _press(tester, LogicalKeyboardKey.space);
    expect(container.read(playbackProvider).playing, isFalse);
    await _press(tester, LogicalKeyboardKey.space);
    expect(container.read(playbackProvider).playing, isTrue);

    // ArrowDown / ArrowUp: volume by 5% and saved at once.
    await _press(tester, LogicalKeyboardKey.arrowDown);
    expect(container.read(playbackProvider).volume, closeTo(0.95, 1e-9));
    await _press(tester, LogicalKeyboardKey.arrowUp);
    expect(container.read(playbackProvider).volume, closeTo(1.0, 1e-9));
    expect(prefs.getDouble('player.volume'), closeTo(1.0, 1e-9));

    // Left / Right: seek 5 seconds.
    await _press(tester, LogicalKeyboardKey.arrowRight);
    expect(engine.seeks.last, const Duration(seconds: 5));
    await _press(tester, LogicalKeyboardKey.arrowLeft);
    expect(engine.seeks.last, Duration.zero);

    // M: mute / unmute.
    await _press(tester, LogicalKeyboardKey.keyM);
    expect(container.read(playbackProvider).muted, isTrue);
    await _press(tester, LogicalKeyboardKey.keyM);
    expect(container.read(playbackProvider).muted, isFalse);

    // L: like; D: dislike clears the like and skips to the next track.
    await _press(tester, LogicalKeyboardKey.keyL);
    await tester.pump(const Duration(milliseconds: 50));
    final db = container.read(databaseProvider);
    expect((await LikesRepository(db).all()).single.sourceId, '1');
    await _press(tester, LogicalKeyboardKey.keyD);
    await tester.pump(const Duration(milliseconds: 100));
    expect(await LikesRepository(db).all(), isEmpty);
    expect((await DislikesRepository(db).all()).single.sourceId, '1');
    expect(container.read(playbackProvider).current?.id, '2');

    // Ctrl+Right: next track from the keyboard.
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await _press(tester, LogicalKeyboardKey.arrowRight);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);

    // Media key works through the in-app key layer too: it toggles play.
    final playingBeforeMedia = container.read(playbackProvider).playing;
    await _press(tester, LogicalKeyboardKey.mediaPlayPause);
    expect(container.read(playbackProvider).playing, isNot(playingBeforeMedia));
  });

  testWidgets('shortcuts do not fire while a TextField has focus', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final db = AppDatabase(NativeDatabase.memory());
    final engine = FakeAudioEngine();
    final container = ProviderContainer(
      overrides: [
        settingsRepositoryProvider.overrideWithValue(
          SettingsRepository(prefs: prefs),
        ),
        databaseProvider.overrideWithValue(db),
        audioEngineProvider.overrideWithValue(engine),
      ],
    );
    addTearDown(() async {
      container.dispose();
      await db.close();
    });
    await container.read(playbackProvider.notifier).playAll([_tracks.first]);
    expect(container.read(playbackProvider).playing, isTrue);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const PlaybackShortcutLayer(
          child: MaterialApp(home: Scaffold(body: TextField())),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byType(TextField));
    await tester.enterText(find.byType(TextField), 'hello');
    await tester.pump();

    await _press(tester, LogicalKeyboardKey.space);
    expect(container.read(playbackProvider).playing, isTrue);
    await _press(tester, LogicalKeyboardKey.keyM);
    expect(container.read(playbackProvider).muted, isFalse);
    await _press(tester, LogicalKeyboardKey.keyL);
    await tester.pump(const Duration(milliseconds: 50));
    expect(await LikesRepository(db).all(), isEmpty);
    await _press(tester, LogicalKeyboardKey.arrowDown);
    expect(container.read(playbackProvider).volume, closeTo(1.0, 1e-9));
    expect(find.text('hello'), findsOneWidget);
  });

  testWidgets('Ctrl+F moves to Search and focuses the search field', (
    tester,
  ) async {
    await _pumpApp(tester);
    expect(find.text('Поиск'), findsOneWidget);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.keyF);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.keyF);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pumpAndSettle();

    expect(find.text('Трек, артист или альбом'), findsOneWidget);
    expect(searchFocusNode.hasFocus, isTrue);
  });
}
