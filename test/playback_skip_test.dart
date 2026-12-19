import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:spacesound/core/db/app_database.dart';
import 'package:spacesound/core/db/library_repository.dart';
import 'package:spacesound/core/providers/audio_providers.dart';
import 'package:spacesound/core/providers/db_providers.dart';
import 'package:spacesound/core/providers/settings_providers.dart';
import 'package:spacesound/core/storage/settings_repository.dart';
import 'package:spacesound/features/player/playback_controller.dart';
import 'package:spacesound/features/sources/models/source_track.dart';

import 'fakes.dart';

const _broken = SourceTrack(
  source: 'soundcloud',
  id: 'broken',
  title: 'Broken Track',
  artist: 'Artist A',
  duration: Duration(seconds: 200),
);

const _good = SourceTrack(
  source: 'soundcloud',
  id: 'good',
  title: 'Good Track',
  artist: 'Artist B',
  duration: Duration(seconds: 200),
);

void main() {
  test('broken track is skipped without flashing in the UI', () async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final db = AppDatabase(NativeDatabase.memory());
    final engine = FakeAudioEngine()..failLoadIds.add('broken');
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
      await container.read(playbackProvider.notifier).shutdown();
      container.dispose();
      await db.close();
    });

    final snapshots = <SourceTrack?>[];
    container.listen(playbackProvider, (previous, next) {
      snapshots.add(next.current);
    }, fireImmediately: false);

    await container.read(playbackProvider.notifier).playAll([_broken, _good]);
    await Future<void>.delayed(const Duration(milliseconds: 120));

    // The broken track never became the current, visible track.
    expect(snapshots.where((track) => track?.id == 'broken'), isEmpty);
    expect(container.read(playbackProvider).current?.id, 'good');
    expect(container.read(playbackProvider).playing, isTrue);

    // It is removed from the unified queue and from recent history.
    final history = await HistoryRepository(db).recent();
    expect(history.map((entry) => entry.sourceId), isNot(contains('broken')));
    expect(
      container.read(playbackProvider).queue.map((track) => track.id),
      contains('good'),
    );

    // Previous does not go back to the broken track.
    await container.read(playbackProvider.notifier).previous();
    await Future<void>.delayed(const Duration(milliseconds: 80));
    expect(container.read(playbackProvider).current?.id, isNot('broken'));
  });
}
