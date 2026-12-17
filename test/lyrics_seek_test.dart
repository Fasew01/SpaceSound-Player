import 'package:drift/native.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:spacesound/core/db/app_database.dart';
import 'package:spacesound/core/i18n/generated/app_localizations.dart';
import 'package:spacesound/core/providers/audio_providers.dart';
import 'package:spacesound/core/providers/db_providers.dart';
import 'package:spacesound/features/lyrics/lrc_parser.dart';
import 'package:spacesound/features/lyrics/lyrics_cache_repository.dart';
import 'package:spacesound/features/lyrics/lyrics_panel.dart';
import 'package:spacesound/features/player/playback_controller.dart';
import 'package:spacesound/features/sources/models/source_track.dart';

import 'fakes.dart';

const _track = SourceTrack(
  source: 'youtube',
  id: 'seek1',
  title: 'Karaoke Song',
  artist: 'Singer',
  duration: Duration(seconds: 200),
);

void main() {
  test('binary search finds lines on backward and forward jumps', () {
    final lines = LrcParser.parse(
      '[00:05.00]Line 1\n[00:15.00]Line 2\n[00:25.00]Line 3\n'
      '[00:35.00]Line 4\n[00:45.00]Line 5',
    );
    expect(LrcParser.currentIndex(lines, const Duration(seconds: 40)), 3);
    // Seek back from line 4 to line 2.
    expect(LrcParser.currentIndex(lines, const Duration(seconds: 16)), 1);
    // Seek far forward to the last line.
    expect(LrcParser.currentIndex(lines, const Duration(seconds: 100)), 4);
    expect(LrcParser.currentIndex(lines, const Duration(seconds: 1)), -1);
  });

  test(
    'seek emits position and seek serial before the engine answers',
    () async {
      final engine = FakeAudioEngine();
      final db = AppDatabase(NativeDatabase.memory());
      final container = ProviderContainer(
        overrides: [
          audioEngineProvider.overrideWithValue(engine),
          databaseProvider.overrideWithValue(db),
        ],
      );
      addTearDown(() async {
        container.dispose();
        await db.close();
      });
      final controller = container.read(playbackProvider.notifier);
      await controller.playAll([_track]);
      final before = container.read(playbackProvider);

      final pending = controller.seek(const Duration(seconds: 15));
      final immediate = container.read(playbackProvider);
      expect(immediate.position, const Duration(seconds: 15));
      expect(immediate.seekSerial, before.seekSerial + 1);

      await pending;
      await controller.seek(const Duration(seconds: 5));
      expect(
        container.read(playbackProvider).position,
        const Duration(seconds: 5),
      );
      expect(
        container.read(playbackProvider).seekSerial,
        before.seekSerial + 2,
      );
    },
  );

  testWidgets('karaoke highlights the line after seek forward and back', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(800, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final db = AppDatabase(NativeDatabase.memory());
    addTearDown(db.close);
    final cache = LyricsCacheRepository(db);
    await cache.write(
      _track.source,
      _track.id,
      Lyrics(
        lines: LrcParser.parse(
          [
            for (var i = 0; i < 10; i++)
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
      ],
    );
    addTearDown(container.dispose);
    addTearDown(container.read(playbackProvider.notifier).shutdown);

    await container.read(playbackProvider.notifier).playAll([_track]);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(
          locale: Locale('ru'),
          supportedLocales: AppLocalizations.supportedLocales,
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          home: Scaffold(
            body: SizedBox(
              width: 600,
              height: 600,
              child: LyricsPanel(track: _track, embedded: true),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    double alphaOf(String text) {
      final style = tester
          .widget<AnimatedDefaultTextStyle>(
            find
                .ancestor(
                  of: find.text(text),
                  matching: find.byType(AnimatedDefaultTextStyle),
                )
                .first,
          )
          .style;
      return style.color?.a ?? 0;
    }

    final controller = container.read(playbackProvider.notifier);
    // Jump far forward to line 9 (40 s).
    await controller.seek(const Duration(seconds: 41));
    await tester.pumpAndSettle();
    expect(alphaOf('Line 9'), closeTo(1.0, 0.05));

    // Seek back to line 2 (10 s).
    await controller.seek(const Duration(seconds: 11));
    await tester.pumpAndSettle();
    expect(alphaOf('Line 3'), closeTo(1.0, 0.05));
    expect(alphaOf('Line 4'), lessThan(0.9));
  });

  testWidgets('long karaoke line wraps left-aligned inside the column bounds', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(900, 700);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final db = AppDatabase(NativeDatabase.memory());
    addTearDown(db.close);
    const longLine =
        'Очень длинная строка караоке, которая должна мягко переноситься '
        'на две или три строки и никогда не выходить за границы колонки';
    final cache = LyricsCacheRepository(db);
    await cache.write(
      _track.source,
      _track.id,
      Lyrics(lines: LrcParser.parse('[00:00.00]$longLine')),
    );
    final engine = FakeAudioEngine();
    final container = ProviderContainer(
      overrides: [
        audioEngineProvider.overrideWithValue(engine),
        databaseProvider.overrideWithValue(db),
      ],
    );
    addTearDown(container.dispose);
    addTearDown(container.read(playbackProvider.notifier).shutdown);

    await container.read(playbackProvider.notifier).playAll([_track]);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(
          locale: Locale('ru'),
          supportedLocales: AppLocalizations.supportedLocales,
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          home: Scaffold(
            body: SizedBox(
              width: 600,
              height: 600,
              child: LyricsPanel(track: _track, embedded: true),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final panelRect = tester.getRect(find.byType(LyricsPanel));
    final texts = tester
        .widgetList<Text>(
          find.descendant(
            of: find.byType(LyricsPanel),
            matching: find.byType(Text),
          ),
        )
        .where((text) => (text.data ?? '').isNotEmpty)
        .toList();
    // The long line is wrapped explicitly onto several single-line widgets,
    // all left-aligned and inside the panel bounds.
    expect(texts.length, greaterThanOrEqualTo(2));
    for (final text in texts) {
      expect(text.textAlign, TextAlign.left);
      final rect = tester.getRect(find.byWidget(text));
      expect(rect.left, greaterThanOrEqualTo(panelRect.left - 0.5));
      expect(rect.right, lessThanOrEqualTo(panelRect.right + 0.5));
    }
    final combined = texts.map((text) => text.data!).join(' ');
    expect(combined.replaceAll(RegExp(r'\s+'), ' '), longLine);
    final size = tester.getSize(
      find
          .ancestor(
            of: find.byWidget(texts.first),
            matching: find.byType(Column),
          )
          .first,
    );
    // The long line wraps onto at least two lines.
    expect(size.height, greaterThan(2 * 31 * 1.35 * 0.9));
    expect(tester.takeException(), isNull);
  });
}
