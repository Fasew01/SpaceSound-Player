import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:spacesound/core/audio/audio_engine.dart';
import 'package:spacesound/core/db/app_database.dart';
import 'package:spacesound/core/db/library_repository.dart';
import 'package:spacesound/core/i18n/generated/app_localizations.dart';
import 'package:spacesound/core/providers/audio_providers.dart';
import 'package:spacesound/core/providers/db_providers.dart';
import 'package:spacesound/core/providers/settings_providers.dart';
import 'package:spacesound/core/storage/settings_repository.dart';
import 'package:spacesound/features/player/playback_controller.dart';
import 'package:spacesound/features/player/presentation/mini_player.dart';
import 'package:spacesound/features/sources/models/source_track.dart';

import 'fakes.dart';

const _trackA = SourceTrack(
  source: 'youtube',
  id: '1',
  title: 'Track One',
  artist: 'Artist A',
  duration: Duration(seconds: 200),
);
const _trackB = SourceTrack(
  source: 'youtube',
  id: '2',
  title: 'Track Two',
  artist: 'Artist B',
  duration: Duration(seconds: 240),
);

Widget _wrap(ProviderContainer container) {
  return UncontrolledProviderScope(
    container: container,
    child: const MaterialApp(
      locale: Locale('ru'),
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: Scaffold(
        body: Align(alignment: Alignment.bottomCenter, child: MiniPlayer()),
      ),
    ),
  );
}

Future<ProviderContainer> _setup(
  WidgetTester tester,
  List<SourceTrack> queue,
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
  await container.read(playbackProvider.notifier).playAll(queue);
  return container;
}

void main() {
  testWidgets('progress tap seeks and is blocked until the track is ready', (
    tester,
  ) async {
    final container = await _setup(tester, [_trackA]);
    await tester.pumpWidget(_wrap(container));
    await tester.pump();

    final bar = find.byKey(const ValueKey('mini_progress_bar'));
    expect(bar, findsOneWidget);
    final rect = tester.getRect(bar);
    expect(rect.height, greaterThanOrEqualTo(16));

    // While the track is still loading, a tap must not seek.
    await tester.tapAt(Offset(rect.left + rect.width * 0.5, rect.center.dy));
    await tester.pump();
    expect(_engineOf(container).seeks, isEmpty);

    _engineOf(container).processing.add(ProcessingState.ready);
    await tester.pump();
    await tester.pump();

    await tester.tapAt(Offset(rect.left + rect.width * 0.5, rect.center.dy));
    await tester.pump();
    final duration = container.read(playbackProvider).duration!;
    expect(_engineOf(container).seeks, isNotEmpty);
    final seek = _engineOf(container).seeks.last;
    expect(
      (seek.inMilliseconds - duration.inMilliseconds * 0.5).abs(),
      lessThan(duration.inMilliseconds * 0.02),
    );
  });

  testWidgets('drag previews the time and seeks only on release', (
    tester,
  ) async {
    final container = await _setup(tester, [_trackA]);
    await tester.pumpWidget(_wrap(container));
    await tester.pump();
    _engineOf(container).processing.add(ProcessingState.ready);
    await tester.pump();
    await tester.pump();

    final bar = find.byKey(const ValueKey('mini_progress_bar'));
    final rect = tester.getRect(bar);
    final fake = _engineOf(container);
    final gesture = await tester.startGesture(
      Offset(rect.left + rect.width * 0.1, rect.center.dy),
    );
    await tester.pump();
    await gesture.moveBy(Offset(rect.width * 0.4, 0));
    await tester.pump();

    // During the drag the label is visible and no seek has been sent yet.
    expect(find.byKey(const ValueKey('mini_progress_time')), findsOneWidget);
    expect(fake.seeks, isEmpty);

    await gesture.up();
    await tester.pump();
    expect(fake.seeks, isNotEmpty);
    final duration = container.read(playbackProvider).duration!;
    final seek = fake.seeks.last;
    expect(
      (seek.inMilliseconds - duration.inMilliseconds * 0.5).abs(),
      lessThan(duration.inMilliseconds * 0.03),
    );
  });

  testWidgets('dislike button is in the mini player and saves the dislike', (
    tester,
  ) async {
    final container = await _setup(tester, [_trackA, _trackB]);
    await tester.pumpWidget(_wrap(container));
    await tester.pump();
    _engineOf(container).processing.add(ProcessingState.ready);
    await tester.pump();
    await tester.pump();

    expect(find.byIcon(Icons.thumb_down_outlined), findsOneWidget);
    await tester.tap(find.byIcon(Icons.thumb_down_outlined));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));

    final db = container.read(databaseProvider);
    final dislikes = await DislikesRepository(db).all();
    expect(dislikes.single.sourceId, '1');
    expect(container.read(playbackProvider).current?.id, '2');
  });
}

FakeAudioEngine _engineOf(ProviderContainer container) =>
    container.read(audioEngineProvider) as FakeAudioEngine;
