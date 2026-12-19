import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:spacesound/core/audio/audio_bitrate_policy.dart';
import 'package:spacesound/core/audio/audio_engine.dart';
import 'package:spacesound/core/db/app_database.dart';
import 'package:spacesound/core/providers/audio_providers.dart';
import 'package:spacesound/core/providers/db_providers.dart';
import 'package:spacesound/core/providers/settings_providers.dart';
import 'package:spacesound/core/storage/settings_repository.dart';
import 'package:spacesound/features/player/playback_controller.dart';
import 'package:spacesound/features/sources/models/source_track.dart';

import 'fakes.dart';

const _longTrack = SourceTrack(
  source: 'youtube',
  id: 'long-track',
  title: 'Long Song',
  artist: 'Artist',
  duration: Duration(minutes: 12),
);

void main() {
  group('AudioBitratePolicy', () {
    test('never lowers quality for latency or short tracks', () {
      final policy = AudioBitratePolicy();
      policy.noteLatency(900);
      expect(policy.lastLatencyMs, 900);
      policy.startTrack('youtube:long-track');
      policy.noteDataSaver(false);
      expect(
        policy.preferLowFor('youtube:long-track', const Duration(minutes: 12)),
        isFalse,
      );
      expect(
        policy.preferLowFor('youtube:short-track', const Duration(minutes: 3)),
        isFalse,
      );
    });

    test('mobile data saver lowers only long tracks', () {
      final policy = AudioBitratePolicy();
      policy.noteDataSaver(true);
      expect(
        policy.preferLowFor('youtube:long-track', const Duration(minutes: 12)),
        isTrue,
      );
      expect(
        policy.preferLowFor('youtube:short-track', const Duration(minutes: 3)),
        isFalse,
      );
    });

    test('two rebuffers open a 10 minute low window for long tracks', () {
      final now = DateTime(2026, 1, 1, 12);
      var clock = now;
      final policy = AudioBitratePolicy(now: () => clock);
      policy.startTrack('youtube:long-track');
      policy.noteRebuffer();
      expect(policy.lowWindowActive, isFalse);
      policy.noteRebuffer();
      expect(policy.lowWindowActive, isTrue);
      expect(
        policy.preferLowFor('youtube:long-track', const Duration(minutes: 12)),
        isTrue,
      );

      clock = now.add(const Duration(minutes: 11));
      expect(policy.lowWindowActive, isFalse);
    });
  });

  test('controller records rebuffers into the shared policy', () async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final db = AppDatabase(NativeDatabase.memory());
    final engine = FakeAudioEngine();
    final policy = AudioBitratePolicy();
    final container = ProviderContainer(
      overrides: [
        settingsRepositoryProvider.overrideWithValue(
          SettingsRepository(prefs: prefs),
        ),
        databaseProvider.overrideWithValue(db),
        audioEngineProvider.overrideWithValue(engine),
        audioBitratePolicyProvider.overrideWithValue(policy),
      ],
    );
    addTearDown(() async {
      await container.read(playbackProvider.notifier).shutdown();
      container.dispose();
      await db.close();
    });

    await container.read(playbackProvider.notifier).playAll([_longTrack]);
    await Future<void>.delayed(const Duration(milliseconds: 80));

    engine.position.add(const Duration(seconds: 1));
    await Future<void>.delayed(const Duration(milliseconds: 40));
    engine.processing.add(ProcessingState.buffering);
    await Future<void>.delayed(const Duration(milliseconds: 40));
    engine.processing.add(ProcessingState.ready);
    await Future<void>.delayed(const Duration(milliseconds: 40));
    engine.processing.add(ProcessingState.buffering);
    await Future<void>.delayed(const Duration(milliseconds: 40));

    expect(policy.lowWindowActive, isTrue);
    expect(
      policy.preferLowFor('youtube:long-track', const Duration(minutes: 12)),
      isTrue,
    );
  });
}
