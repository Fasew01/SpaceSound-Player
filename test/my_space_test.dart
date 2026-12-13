import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:spacesound/core/db/app_database.dart';
import 'package:spacesound/core/db/library_repository.dart';
import 'package:spacesound/core/providers/db_providers.dart';
import 'package:spacesound/core/providers/network_providers.dart';
import 'package:spacesound/features/my_space/domain/match_score.dart';
import 'package:spacesound/features/my_space/presentation/my_space_controller.dart';
import 'package:spacesound/features/sources/models/source_track.dart';

import 'fakes.dart';

const _full = SourceTrack(
  source: 'soundcloud',
  id: '1',
  title: 'Chill Piano',
  artist: 'Daft Punk',
  duration: Duration(seconds: 210),
);
const _duplicate = SourceTrack(
  source: 'soundcloud',
  id: '2',
  title: 'chill piano (Remix)',
  artist: 'daft punk',
  duration: Duration(seconds: 215),
);
const _preview = SourceTrack(
  source: 'soundcloud',
  id: '3',
  title: 'Chill Piano Clip',
  artist: 'Daft Punk',
  duration: Duration(seconds: 30),
  isPreview: true,
);
const _short = SourceTrack(
  source: 'soundcloud',
  id: '4',
  title: 'Teaser',
  artist: 'Daft Punk',
  duration: Duration(seconds: 40),
);

void main() {
  late AppDatabase db;
  late FakeMusicSource source;
  late ProviderContainer container;

  setUp(() {
    db = AppDatabase(NativeDatabase.memory());
    source = FakeMusicSource(const [_full, _duplicate, _preview, _short]);
    container = ProviderContainer(
      overrides: [
        databaseProvider.overrideWithValue(db),
        soundCloudSourceProvider.overrideWith((ref) async => source),
      ],
    );
  });

  tearDown(() async {
    container.dispose();
    await db.close();
  });

  test('keeps full tracks, drops previews, shorts and duplicates', () async {
    final controller = container.read(mySpaceProvider.notifier);
    await controller.loadMore();

    final tracks = container.read(mySpaceProvider).tracks;
    expect(tracks, hasLength(1));
    expect(tracks.single.id, '1');
  });

  test('uses liked artist names as search seeds', () async {
    await LikesRepository(db).toggle(
      const SourceTrack(
        source: 'soundcloud',
        id: '99',
        title: 'X',
        artist: 'Daft Punk',
      ),
    );
    final controller = container.read(mySpaceProvider.notifier);
    await controller.loadMore();

    expect(
      container.read(mySpaceProvider.notifier).currentQueries,
      anyElement(startsWith('Daft Punk')),
    );
  });

  test('mood switch asks for new music with the mood words', () async {
    final controller = container.read(mySpaceProvider.notifier);
    await controller.loadMore();
    await controller.setMood(Mood.energy);

    expect(
      container.read(mySpaceProvider.notifier).currentQueries,
      anyElement(contains('dance')),
    );
    expect(container.read(mySpaceProvider).mood, Mood.energy);
  });

  test('falls back to the mood genre without likes and history', () async {
    final controller = container.read(mySpaceProvider.notifier);
    await controller.loadMore();

    expect(
      container.read(mySpaceProvider.notifier).currentQueries,
      anyElement(contains('ambient')),
    );
  });
}
