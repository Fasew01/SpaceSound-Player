import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:spacesound/core/backup/profile_backup.dart';
import 'package:spacesound/core/db/app_database.dart';
import 'package:spacesound/core/db/library_repository.dart';
import 'package:spacesound/core/providers/audio_providers.dart';
import 'package:spacesound/core/providers/db_providers.dart';
import 'package:spacesound/core/providers/settings_providers.dart';
import 'package:spacesound/core/storage/settings_repository.dart';
import 'package:spacesound/features/player/playback_controller.dart';
import 'package:spacesound/features/sources/models/source_track.dart';

import 'fakes.dart';

const _track = SourceTrack(
  source: 'soundcloud',
  id: '1',
  title: 'First',
  artist: 'Artist',
  duration: Duration(seconds: 200),
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('settings sanitize volume and load defaults', () async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final repo = SettingsRepository(prefs: prefs);

    expect(repo.load().volume, 1.0);
    expect(repo.load().muted, isFalse);
    expect(SettingsRepository.sanitizeVolume(null), 1.0);
    expect(SettingsRepository.sanitizeVolume(double.nan), 1.0);
    expect(SettingsRepository.sanitizeVolume(-2), 0.0);
    expect(SettingsRepository.sanitizeVolume(7), 1.0);
    expect(SettingsRepository.sanitizeVolume(0.37), closeTo(0.37, 1e-9));

    await prefs.setDouble('player.volume', 9.0);
    expect(repo.load().volume, 1.0);
    await prefs.setDouble('player.volume', -1.0);
    expect(repo.load().volume, 0.0);
    await prefs.setDouble('player.volume', double.infinity);
    expect(repo.load().volume, 1.0);
  });

  test('restores saved volume and mute before the first track', () async {
    SharedPreferences.setMockInitialValues({
      'player.volume': 0.42,
      'player.muted': true,
    });
    final prefs = await SharedPreferences.getInstance();
    final repo = SettingsRepository(prefs: prefs);
    final engine = FakeAudioEngine();
    final db = AppDatabase(NativeDatabase.memory());
    final container = ProviderContainer(
      overrides: [
        settingsRepositoryProvider.overrideWithValue(repo),
        databaseProvider.overrideWithValue(db),
        audioEngineProvider.overrideWithValue(engine),
      ],
    );
    addTearDown(() async {
      container.dispose();
      await db.close();
    });

    final initial = container.read(playbackProvider);
    expect(initial.volume, 0);
    expect(initial.muted, isTrue);

    await container.read(playbackProvider.notifier).playAll([_track]);
    // The engine receives the restored (muted) volume while loading.
    expect(engine.volumes, isNotEmpty);
    expect(engine.volumes.first, 0);

    await container.read(playbackProvider.notifier).toggleMute();
    expect(container.read(playbackProvider).volume, closeTo(0.42, 1e-9));
    expect(container.read(playbackProvider).muted, isFalse);
    expect(repo.load().muted, isFalse);
    expect(repo.load().volume, closeTo(0.42, 1e-9));
  });

  test('volume change is debounced and clamped', () async {
    SharedPreferences.setMockInitialValues({'player.volume': 1.0});
    final prefs = await SharedPreferences.getInstance();
    final repo = SettingsRepository(prefs: prefs);
    final engine = FakeAudioEngine();
    final db = AppDatabase(NativeDatabase.memory());
    final container = ProviderContainer(
      overrides: [
        settingsRepositoryProvider.overrideWithValue(repo),
        databaseProvider.overrideWithValue(db),
        audioEngineProvider.overrideWithValue(engine),
      ],
    );
    addTearDown(() async {
      container.dispose();
      await db.close();
    });
    final controller = container.read(playbackProvider.notifier);

    await controller.setVolume(0.2);
    await controller.setVolume(0.35);
    await controller.setVolume(3.0);
    expect(container.read(playbackProvider).volume, 1.0);
    await controller.setVolume(-1.0);
    // Still not written: the debounce timer is pending.
    expect(repo.load().volume, 1.0);

    await controller.setVolume(0.35);
    // Wait for the 400 ms debounce to write the last value once.
    await Future<void>.delayed(const Duration(milliseconds: 500));
    expect(repo.load().volume, closeTo(0.35, 1e-9));
  });

  test('mute saves at once and restores the last non-zero volume', () async {
    SharedPreferences.setMockInitialValues({'player.volume': 0.75});
    final prefs = await SharedPreferences.getInstance();
    final repo = SettingsRepository(prefs: prefs);
    final engine = FakeAudioEngine();
    final db = AppDatabase(NativeDatabase.memory());
    final container = ProviderContainer(
      overrides: [
        settingsRepositoryProvider.overrideWithValue(repo),
        databaseProvider.overrideWithValue(db),
        audioEngineProvider.overrideWithValue(engine),
      ],
    );
    addTearDown(() async {
      container.dispose();
      await db.close();
    });
    final controller = container.read(playbackProvider.notifier);

    expect(container.read(playbackProvider).volume, 0.75);
    await controller.toggleMute();
    expect(container.read(playbackProvider).volume, 0);
    expect(container.read(playbackProvider).muted, isTrue);
    expect(repo.load().muted, isTrue);
    expect(repo.load().volume, closeTo(0.75, 1e-9));

    await controller.toggleMute();
    expect(container.read(playbackProvider).volume, closeTo(0.75, 1e-9));
    expect(container.read(playbackProvider).muted, isFalse);
    expect(repo.load().muted, isFalse);
  });

  test(
    'backup export and import keep dislikes and playback settings',
    () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final repo = SettingsRepository(prefs: prefs);
      final db = AppDatabase(NativeDatabase.memory());
      await repo.savePlaybackVolume(volume: 0.65, muted: true);
      await DislikesRepository(db).add(
        const SourceTrack(
          source: 'youtube',
          id: 'd1',
          title: 'Bad',
          artist: 'A',
        ),
      );

      final data = await ProfileBackup.exportData(db, settings: repo);
      expect(data['version'], 2);
      expect(data['dislikes'], hasLength(1));
      expect(data['playback'], {'volume': 0.65, 'muted': true});

      await db.close();
      SharedPreferences.setMockInitialValues({});
      final prefs2 = await SharedPreferences.getInstance();
      final repo2 = SettingsRepository(prefs: prefs2);
      final db2 = AppDatabase(NativeDatabase.memory());
      addTearDown(db2.close);
      await ProfileBackup.importData(db2, data, settings: repo2);

      final restored = await DislikesRepository(db2).all();
      expect(restored.single.sourceId, 'd1');
      expect(repo2.load().volume, closeTo(0.65, 1e-9));
      expect(repo2.load().muted, isTrue);
    },
  );
}
