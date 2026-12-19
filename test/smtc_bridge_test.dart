import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:spacesound/core/audio/smtc_bridge.dart';
import 'package:spacesound/core/db/app_database.dart';
import 'package:spacesound/core/providers/audio_providers.dart';
import 'package:spacesound/core/providers/db_providers.dart';
import 'package:spacesound/core/providers/settings_providers.dart';
import 'package:spacesound/core/storage/settings_repository.dart';
import 'package:spacesound/features/player/playback_controller.dart';
import 'package:spacesound/features/sources/models/source_track.dart';

import 'fakes.dart';

final _tracks = <SourceTrack>[
  const SourceTrack(
    source: 'soundcloud',
    id: '1',
    title: 'Track One',
    artist: 'Artist A',
    duration: Duration(seconds: 200),
  ),
  const SourceTrack(
    source: 'soundcloud',
    id: '2',
    title: 'Track Two',
    artist: 'Artist B',
    duration: Duration(seconds: 210),
  ),
];

final class _FakeSmtcBridge implements SmtcBridge {
  final List<SmtcPlaybackInfo> updates = <SmtcPlaybackInfo>[];
  final List<String> statuses = <String>[];
  SmtcButton? lastButton;
  int closed = 0;

  @override
  Future<void> update(SmtcPlaybackInfo info) async {
    updates.add(info);
    statuses.add(info.status);
  }

  @override
  Future<void> close() async {
    closed++;
  }

  @override
  Future<void> attach(
    Future<void> Function(SmtcButton button) onButton,
  ) async {}
}

void main() {
  test(
    'SMTC button mapping drives the player and reports Playing/Paused',
    () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final db = AppDatabase(NativeDatabase.memory());
      final engine = FakeAudioEngine();
      final bridge = _FakeSmtcBridge();
      final container = ProviderContainer(
        overrides: [
          settingsRepositoryProvider.overrideWithValue(
            SettingsRepository(prefs: prefs),
          ),
          databaseProvider.overrideWithValue(db),
          audioEngineProvider.overrideWithValue(engine),
          smtcBridgeProvider.overrideWithValue(bridge),
        ],
      );
      addTearDown(() async {
        await container.read(playbackProvider.notifier).shutdown();
        container.dispose();
        await db.close();
      });

      await container.read(playbackProvider.notifier).playAll(_tracks);
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(container.read(playbackProvider).playing, isTrue);
      expect(bridge.statuses, contains('playing'));
      expect(bridge.updates.last.title, 'Track One');

      final notifier = container.read(playbackProvider.notifier);
      final handler = SmtcButtonHandler(
        onPlay: () async {
          if (!container.read(playbackProvider).playing) {
            await notifier.togglePlay();
          }
        },
        onPause: () async => notifier.pause(),
        onNext: () async => notifier.next(),
        onPrevious: () async => notifier.previous(),
        onStop: () async => notifier.pause(),
      );

      // Pause -> Paused.
      await handler.handle(SmtcButton.pause);
      expect(container.read(playbackProvider).playing, isFalse);
      expect(bridge.statuses.last, 'paused');

      // Play -> Playing.
      await handler.handle(SmtcButton.play);
      expect(container.read(playbackProvider).playing, isTrue);
      expect(bridge.statuses.last, 'playing');

      // Next -> next track, Playing.
      await handler.handle(SmtcButton.next);
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(container.read(playbackProvider).current?.id, '2');
      expect(bridge.statuses.last, 'playing');

      // Previous -> first track, Playing.
      await handler.handle(SmtcButton.previous);
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(container.read(playbackProvider).current?.id, '1');
      expect(bridge.statuses.last, 'playing');

      // Stop -> Paused.
      await handler.handle(SmtcButton.stop);
      expect(container.read(playbackProvider).playing, isFalse);
      expect(bridge.statuses.last, 'paused');
    },
  );

  test('smtcButtonFromName parses every native button name', () {
    for (final name in const ['play', 'pause', 'stop', 'next', 'previous']) {
      expect(smtcButtonFromName(name), isNotNull);
    }
    expect(smtcButtonFromName('foo'), isNull);
  });
}
