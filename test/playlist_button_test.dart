import 'package:drift/native.dart';
import 'package:flutter/gestures.dart';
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
import 'package:spacesound/features/lyrics/lyrics_panel.dart';
import 'package:spacesound/features/lyrics/lyrics_providers.dart';
import 'package:spacesound/features/lyrics/lyrics_source.dart';
import 'package:spacesound/features/player/playback_controller.dart';
import 'package:spacesound/features/player/presentation/mini_player.dart';
import 'package:spacesound/features/player/presentation/player_screen.dart';
import 'package:spacesound/features/sources/models/source_track.dart';
import 'package:spacesound/shared/widgets/cover_art.dart';

import 'fakes.dart';

const _track = SourceTrack(
  source: 'soundcloud',
  id: 'pl-1',
  title: 'Get Lucky',
  artist: 'Daft Punk',
  duration: Duration(seconds: 248),
);

Future<ProviderContainer> _setup(
  WidgetTester tester, {
  List<SourceTrack> queue = const [_track],
}) async {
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
  await container.read(playbackProvider.notifier).playAll(queue);
  return container;
}

Widget _miniPlayer(ProviderContainer container) {
  return UncontrolledProviderScope(
    container: container,
    child: const MaterialApp(
      locale: Locale('en'),
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: Scaffold(
        body: Align(alignment: Alignment.bottomCenter, child: MiniPlayer()),
      ),
    ),
  );
}

Widget _fullPlayer(ProviderContainer container) {
  return UncontrolledProviderScope(
    container: container,
    child: const MaterialApp(
      locale: Locale('en'),
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: PlayerScreen(),
    ),
  );
}

void main() {
  testWidgets(
    'mini player opens the playlist picker and adds the current track',
    (tester) async {
      final container = await _setup(tester);
      final db = container.read(databaseProvider);
      final repository = PlaylistRepository(db);
      final playlistId = await repository.create('Road trip');

      await tester.pumpWidget(_miniPlayer(container));
      await tester.pumpAndSettle();

      expect(find.byIcon(Icons.playlist_add_rounded), findsOneWidget);
      expect(find.byTooltip('Add to playlist'), findsOneWidget);

      await tester.tap(find.byIcon(Icons.playlist_add_rounded));
      await tester.pumpAndSettle();
      expect(find.text('Add to playlist'), findsOneWidget);
      expect(find.text('Road trip'), findsOneWidget);
      expect(find.text('No playlists yet'), findsNothing);

      await tester.tap(find.text('Road trip'));
      await tester.pumpAndSettle();

      expect(find.text('Added to playlist "Road trip"'), findsOneWidget);
      expect(await repository.contains(playlistId, _track), isTrue);

      // Let the SnackBar disappear so it does not cover the bottom bar.
      await tester.pump(const Duration(seconds: 5));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(find.byIcon(Icons.playlist_add_check_rounded), findsOneWidget);

      // Unchecking in the picker removes the track again.
      await tester.tap(find.byIcon(Icons.playlist_add_check_rounded));
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<CheckboxListTile>(
              find.byKey(ValueKey('playlist_toggle_$playlistId')),
            )
            .value,
        isTrue,
      );
      await tester.tap(find.byKey(ValueKey('playlist_toggle_$playlistId')));
      await tester.pumpAndSettle();
      expect(find.text('Removed from playlist "Road trip"'), findsOneWidget);
      expect(await repository.contains(playlistId, _track), isFalse);

      await tester.pump(const Duration(seconds: 5));
      await tester.pumpAndSettle();
    },
  );

  testWidgets(
    'full player shows the playlist button and adds from its picker',
    (tester) async {
      final container = await _setup(tester);
      final db = container.read(databaseProvider);
      final repository = PlaylistRepository(db);
      final playlistId = await repository.create('Favorites');

      await tester.pumpWidget(_fullPlayer(container));
      await tester.pumpAndSettle();

      expect(find.text('Now playing'), findsOneWidget);
      // The playlist action lives in the compact header now: no ⋮ menu.
      expect(find.byIcon(Icons.playlist_add_rounded), findsOneWidget);
      expect(find.byIcon(Icons.more_vert), findsNothing);
      expect(find.byIcon(Icons.thumb_down_outlined), findsOneWidget);

      await tester.tap(find.byIcon(Icons.playlist_add_rounded));
      await tester.pumpAndSettle();
      expect(find.text('Add to playlist'), findsOneWidget);
      expect(find.text('Favorites'), findsOneWidget);

      await tester.tap(find.byKey(ValueKey('playlist_toggle_$playlistId')));
      await tester.pumpAndSettle();
      expect(find.text('Added to playlist "Favorites"'), findsOneWidget);
      expect(await repository.contains(playlistId, _track), isTrue);

      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();

      await tester.pump(const Duration(seconds: 5));
      await tester.pumpAndSettle();
    },
  );

  testWidgets('picker creates a new playlist with the track when none exist', (
    tester,
  ) async {
    final container = await _setup(tester);
    final db = container.read(databaseProvider);
    final repository = PlaylistRepository(db);

    await tester.pumpWidget(_miniPlayer(container));
    await tester.pumpAndSettle();
    await tester.tap(find.byIcon(Icons.playlist_add_rounded));
    await tester.pumpAndSettle();
    expect(find.text('No playlists yet'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('playlist_picker_create')));
    await tester.pumpAndSettle();
    expect(find.text('New playlist'), findsOneWidget);

    await tester.enterText(find.byType(TextField), 'Night drive');
    await tester.tap(find.byKey(const ValueKey('playlist_name_confirm')));
    await tester.pumpAndSettle();

    expect(find.text('Added to playlist "Night drive"'), findsOneWidget);
    final playlists = await repository.all();
    expect(playlists.single.name, 'Night drive');
    expect(playlists.single.tracks.map((track) => track.id), ['pl-1']);
    expect(find.text('Night drive'), findsOneWidget);

    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
  });

  testWidgets('mini player does not overflow on a narrow screen', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final container = await _setup(tester);

    await tester.pumpWidget(_miniPlayer(container));
    await tester.pumpAndSettle();

    expect(find.byIcon(Icons.playlist_add_rounded), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('wide player keeps lyrics separated and controls airy', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1440, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final container = await _setup(tester);
    final db = container.read(databaseProvider);
    final repository = PlaylistRepository(db);
    final playlistId = await repository.create('Road trip');

    await tester.pumpWidget(_fullPlayer(container));
    await tester.pumpAndSettle();

    // The cover is larger and the karaoke column clearly separated from it.
    final coverRect = tester.getRect(find.byType(CoverArt));
    final lyricsRect = tester.getRect(find.byType(LyricsPanel));
    expect(coverRect.width, greaterThanOrEqualTo(400));
    expect(coverRect.right + 24, lessThanOrEqualTo(lyricsRect.left));

    // The playlist action lives on the cover, not in the top-right corner.
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: Offset.zero);
    addTearDown(mouse.removePointer);
    await mouse.moveTo(coverRect.center);
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(find.byTooltip('Shuffle'), findsOneWidget);
    expect(find.byTooltip('Add to playlist'), findsOneWidget);

    // Transport buttons have breathing room and do not touch each other.
    Rect iconRect(IconData icon) => tester.getRect(find.byIcon(icon));
    final shuffleRect = iconRect(Icons.shuffle_rounded);
    final previousRect = iconRect(Icons.skip_previous_rounded);
    final nextRect = iconRect(Icons.skip_next_rounded);
    final repeatRect = iconRect(Icons.repeat_rounded);
    expect(shuffleRect.right + 4, lessThan(previousRect.left));
    expect(nextRect.right + 4, lessThan(repeatRect.left));

    // Hover highlights the overlay button with a brighter backplate.
    final shuffleButton = tester.widget<IconButton>(
      find.ancestor(
        of: find.byIcon(Icons.shuffle_rounded),
        matching: find.byType(IconButton),
      ),
    );
    final background = shuffleButton.style?.backgroundColor;
    expect(background, isNotNull);
    expect(
      background!.resolve({WidgetState.hovered}),
      isNot(background.resolve({})),
    );

    await tester.tap(find.byIcon(Icons.playlist_add_rounded));
    await tester.pumpAndSettle();
    expect(find.text('Add to playlist'), findsOneWidget);
    expect(find.text('Road trip'), findsOneWidget);

    await tester.tap(find.byKey(ValueKey('playlist_toggle_$playlistId')));
    await tester.pumpAndSettle();
    expect(find.text('Added to playlist "Road trip"'), findsOneWidget);
    expect(await repository.contains(playlistId, _track), isTrue);
    expect(find.byIcon(Icons.playlist_add_check_rounded), findsOneWidget);

    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'narrow full player wraps long title and many artists without overflow',
    (tester) async {
      tester.view.physicalSize = const Size(320, 640);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final container = await _setup(
        tester,
        queue: const [
          SourceTrack(
            source: 'soundcloud',
            id: 'long-1',
            title:
                'A Very Long Track Title That Keeps Going And Going For Lines',
            artist:
                'Artist One, Artist Two, Artist Three, Artist Four, '
                'Artist Five & Artist Six',
            album: 'An Equally Long Album Name For Layout Testing',
            duration: Duration(seconds: 200),
          ),
        ],
      );

      await tester.pumpWidget(_fullPlayer(container));
      // The long title runs a continuous marquee, so pump fixed frames
      // instead of waiting for the ticker to settle.
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));

      expect(tester.takeException(), isNull);
      expect(find.text('Now playing'), findsOneWidget);
      expect(find.byIcon(Icons.playlist_add_rounded), findsOneWidget);
      expect(find.byIcon(Icons.more_vert), findsNothing);
      expect(
        find.byKey(const ValueKey('player_title_marquee')),
        findsOneWidget,
      );
      // Mobile player keeps only title and clickable artist lines; the album
      // line is intentionally not shown.
      expect(
        find.text('An Equally Long Album Name For Layout Testing'),
        findsNothing,
      );
    },
  );
}
