import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:spacesound/core/db/app_database.dart';
import 'package:spacesound/core/i18n/generated/app_localizations.dart';
import 'package:spacesound/core/providers/audio_providers.dart';
import 'package:spacesound/core/providers/db_providers.dart';
import 'package:spacesound/core/providers/settings_providers.dart';
import 'package:spacesound/core/storage/settings_repository.dart';
import 'package:spacesound/features/lyrics/lyrics_providers.dart';
import 'package:spacesound/features/lyrics/lyrics_source.dart';
import 'package:spacesound/features/player/playback_controller.dart';
import 'package:spacesound/features/player/presentation/mini_player.dart';
import 'package:spacesound/features/sources/models/source_track.dart';
import 'package:spacesound/shared/widgets/artist_link.dart';

import 'fakes.dart';

const _track = SourceTrack(
  source: 'soundcloud',
  id: 'android-1',
  title: 'Get Lucky',
  artist: 'Daft Punk',
  duration: Duration(seconds: 248),
);

void main() {
  testWidgets(
    'Android mini player shows only five controls and opens full player on artist tap',
    (tester) async {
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

      final router = GoRouter(
        initialLocation: '/',
        routes: [
          GoRoute(
            path: '/',
            builder: (context, state) => const Scaffold(
              body: Align(
                alignment: Alignment.bottomCenter,
                child: MiniPlayer(android: true),
              ),
            ),
          ),
          GoRoute(
            path: '/player',
            builder: (context, state) =>
                const Scaffold(body: Text('FULL PLAYER')),
          ),
          GoRoute(
            path: '/artist/:name',
            builder: (context, state) =>
                Scaffold(body: Text('ARTIST ${state.pathParameters['name']}')),
          ),
        ],
      );
      addTearDown(router.dispose);

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp.router(
            locale: const Locale('en'),
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            routerConfig: router,
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Only back, play/pause, forward, like and dislike remain.
      expect(find.byIcon(Icons.skip_previous_rounded), findsOneWidget);
      expect(find.byIcon(Icons.pause_rounded), findsOneWidget);
      expect(find.byIcon(Icons.skip_next_rounded), findsOneWidget);
      expect(find.byIcon(Icons.favorite_border_rounded), findsOneWidget);
      expect(find.byIcon(Icons.thumb_down_outlined), findsOneWidget);
      expect(find.byIcon(Icons.playlist_add_rounded), findsNothing);
      expect(find.byIcon(Icons.volume_up), findsNothing);
      expect(find.byIcon(Icons.shuffle_rounded), findsNothing);
      expect(find.byIcon(Icons.repeat_rounded), findsNothing);
      expect(find.byIcon(Icons.queue_music_rounded), findsNothing);
      expect(find.byType(ArtistLink), findsNothing);

      await tester.tap(find.text('Daft Punk'));
      await tester.pumpAndSettle();
      expect(find.text('FULL PLAYER'), findsOneWidget);
      expect(find.textContaining('ARTIST'), findsNothing);
    },
  );
}
