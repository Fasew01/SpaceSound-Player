import 'dart:async';

import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:spacesound/core/db/app_database.dart';
import 'package:spacesound/core/i18n/generated/app_localizations.dart';
import 'package:spacesound/core/providers/audio_providers.dart';
import 'package:spacesound/core/providers/db_providers.dart';
import 'package:spacesound/core/providers/settings_providers.dart';
import 'package:spacesound/core/storage/settings_repository.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:spacesound/features/lyrics/lrc_parser.dart';
import 'package:spacesound/features/lyrics/lyrics_cache_repository.dart';
import 'package:spacesound/features/lyrics/lyrics_panel.dart';
import 'package:spacesound/features/lyrics/lyrics_providers.dart';
import 'package:spacesound/features/lyrics/lyrics_source.dart';
import 'package:spacesound/features/player/playback_controller.dart';
import 'package:spacesound/features/sources/models/source_track.dart';

import 'fakes.dart';

const _first = SourceTrack(
  source: 'youtube',
  id: 'fs-first',
  title: 'Alpha Song',
  artist: 'Singer One',
  duration: Duration(seconds: 200),
);

const _second = SourceTrack(
  source: 'youtube',
  id: 'fs-second',
  title: 'Beta Song',
  artist: 'Singer Two',
  duration: Duration(seconds: 180),
);

final class _GatedSource implements LyricsSource {
  _GatedSource(this.gate, this.lyrics);

  final Completer<void> gate;
  final Lyrics lyrics;
  final List<String> titles = <String>[];

  @override
  String get id => 'gated';

  @override
  bool get providesSynced => true;

  @override
  Future<Lyrics?> fetchLyrics({
    required String title,
    required String artist,
    String? album,
    Duration? duration,
  }) async {
    titles.add(title);
    await gate.future;
    return lyrics;
  }
}

void main() {
  testWidgets(
    'fullscreen lyrics clears old text, resets scroll and loads new track',
    (tester) async {
      tester.view.physicalSize = const Size(800, 900);
      tester.view.devicePixelRatio = 1;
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
        _first.source,
        _first.id,
        Lyrics(
          lines: LrcParser.parse(
            [
              for (var i = 0; i < 10; i++)
                '[00:${(i * 5).toString().padLeft(2, '0')}.00]Alpha line ${i + 1}',
            ].join('\n'),
          ),
        ),
      );
      final gate = Completer<void>();
      final source = _GatedSource(
        gate,
        Lyrics(
          lines: LrcParser.parse(
            '[00:00.00]Beta line 1\n[00:05.00]Beta line 2',
          ),
        ),
      );
      final engine = FakeAudioEngine();
      final container = ProviderContainer(
        overrides: [
          audioEngineProvider.overrideWithValue(engine),
          databaseProvider.overrideWithValue(db),
          settingsRepositoryProvider.overrideWithValue(settings),
          lyricsCascadeProvider.overrideWithValue(LyricsCascade([source])),
        ],
      );
      addTearDown(container.dispose);
      addTearDown(container.read(playbackProvider.notifier).shutdown);

      await container.read(playbackProvider.notifier).playAll([
        _first,
        _second,
      ]);

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const MaterialApp(
            locale: Locale('en'),
            supportedLocales: AppLocalizations.supportedLocales,
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            home: Scaffold(body: _FullscreenLauncher()),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byIcon(Icons.fullscreen));
      await tester.pumpAndSettle();
      expect(find.byType(FullscreenLyrics), findsOneWidget);
      Finder inFullscreen(Finder finder) =>
          find.descendant(of: find.byType(FullscreenLyrics), matching: finder);
      expect(inFullscreen(find.text('Alpha line 1')), findsOneWidget);
      expect(inFullscreen(find.textContaining('Beta')), findsNothing);

      // Scroll and highlight the last line of the first track.
      await container
          .read(playbackProvider.notifier)
          .seek(const Duration(seconds: 41));
      await tester.pumpAndSettle();
      final scrollable = inFullscreen(find.byType(Scrollable));
      expect(
        tester.state<ScrollableState>(scrollable).position.pixels,
        greaterThan(0),
      );
      expect(
        tester
            .widget<AnimatedDefaultTextStyle>(
              find
                  .ancestor(
                    of: inFullscreen(find.text('Alpha line 9')),
                    matching: find.byType(AnimatedDefaultTextStyle),
                  )
                  .first,
            )
            .style
            .color
            ?.a,
        closeTo(1.0, 0.05),
      );

      // Switch to the next track: the old text must vanish immediately and
      // loading for the new track starts from the top.
      await container.read(playbackProvider.notifier).next();
      await tester.pump();
      await tester.pump();
      expect(inFullscreen(find.text('Alpha line 1')), findsNothing);
      expect(inFullscreen(find.text('Alpha line 9')), findsNothing);
      expect(
        inFullscreen(find.byType(CircularProgressIndicator)),
        findsOneWidget,
      );
      // The cached first track may refresh its variants in the background;
      // the new track is always the last request.
      expect(source.titles.last, 'Beta Song');
      expect(_second.id, container.read(playbackProvider).current?.id);

      gate.complete();
      await tester.pumpAndSettle();
      expect(inFullscreen(find.text('Beta line 1')), findsOneWidget);
      expect(inFullscreen(find.textContaining('Alpha')), findsNothing);
      expect(tester.state<ScrollableState>(scrollable).position.pixels, 0);
      expect(
        tester
            .widget<AnimatedDefaultTextStyle>(
              find
                  .ancestor(
                    of: inFullscreen(find.text('Beta line 1')),
                    matching: find.byType(AnimatedDefaultTextStyle),
                  )
                  .first,
            )
            .style
            .color
            ?.a,
        closeTo(1.0, 0.05),
      );
      expect(tester.takeException(), isNull);
    },
  );
}

/// Mirrors the narrow player panel so the header fullscreen button is present.
class _FullscreenLauncher extends ConsumerWidget {
  const _FullscreenLauncher();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final track = ref.watch(playbackProvider.select((state) => state.current));
    if (track == null) return const SizedBox.shrink();
    return LyricsPanel(track: track);
  }
}
