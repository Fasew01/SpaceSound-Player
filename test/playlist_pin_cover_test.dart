import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:spacesound/core/db/app_database.dart';
import 'package:spacesound/core/db/library_repository.dart';
import 'package:spacesound/core/i18n/generated/app_localizations.dart';
import 'package:spacesound/core/providers/db_providers.dart';
import 'package:spacesound/features/library/presentation/playlist_cover.dart';
import 'package:spacesound/features/library/presentation/playlist_detail_screen.dart';
import 'package:spacesound/shared/widgets/cover_art.dart';

void main() {
  late AppDatabase db;
  late ProviderContainer container;

  setUp(() {
    db = AppDatabase(NativeDatabase.memory());
    container = ProviderContainer(
      overrides: [databaseProvider.overrideWithValue(db)],
    );
  });

  tearDown(() async {
    container.dispose();
    await db.close();
  });

  test('pins up to three playlists and rejects a fourth', () async {
    await container.read(playlistsProvider.future);
    final controller = container.read(playlistsProvider.notifier);
    final ids = <int>[];
    for (var i = 0; i < 4; i++) {
      ids.add(await controller.create('Playlist $i'));
    }

    expect(await controller.togglePinned(ids[0]), isTrue);
    expect(await controller.togglePinned(ids[1]), isTrue);
    expect(await controller.togglePinned(ids[2]), isTrue);
    expect(await controller.togglePinned(ids[3]), isFalse);

    var playlists = container.read(playlistsProvider).value!;
    final pinned = playlists.where((playlist) => playlist.isPinned).toList();
    expect(pinned, hasLength(3));
    expect(
      pinned.map((playlist) => playlist.pinnedOrder).toSet(),
      equals({0, 1, 2}),
    );
    expect(
      playlists.firstWhere((playlist) => playlist.id == ids[3]).isPinned,
      isFalse,
    );

    // Unpinning frees one slot and the fourth playlist can be pinned.
    expect(await controller.togglePinned(ids[0]), isTrue);
    expect(await controller.togglePinned(ids[3]), isTrue);
    playlists = container.read(playlistsProvider).value!;
    expect(playlists.where((playlist) => playlist.isPinned), hasLength(3));

    // The pinned state is stored in the database too.
    final stored = await PlaylistRepository(db).all();
    expect(stored.where((playlist) => playlist.isPinned), hasLength(3));
    expect(
      stored.firstWhere((playlist) => playlist.id == ids[1]).pinnedOrder,
      isNotNull,
    );
  });

  test('imports a custom cover into app data and persists it', () async {
    final temp = await Directory.systemTemp.createTemp('spacesound_cover');
    addTearDown(() async {
      if (await temp.exists()) await temp.delete(recursive: true);
    });
    final source = File(p.join(temp.path, 'source.png'))
      ..writeAsBytesSync([1, 2, 3, 4, 5]);
    final appDir = Directory(p.join(temp.path, 'app'));

    final saved = await importPlaylistCoverFile(
      sourcePath: source.path,
      playlistId: 7,
      appDir: appDir,
    );
    expect(saved, isNotNull);
    final copied = File(saved!);
    expect(await copied.exists(), isTrue);
    expect(p.basename(p.dirname(saved)), 'playlist_covers');
    expect(await copied.readAsBytes(), equals([1, 2, 3, 4, 5]));

    // Moving or deleting the original image does not lose the cover.
    await source.delete();
    expect(await copied.exists(), isTrue);

    await container.read(playlistsProvider.future);
    final controller = container.read(playlistsProvider.notifier);
    final id = await controller.create('Covered');
    await controller.setCover(id, saved);

    final stored = await PlaylistRepository(db).get(id);
    expect(stored.coverPath, saved);

    final reloaded = container
        .read(playlistsProvider)
        .value!
        .firstWhere((playlist) => playlist.id == id);
    expect(reloaded.coverPath, saved);

    await controller.setCover(id, null);
    expect(
      container
          .read(playlistsProvider)
          .value!
          .firstWhere((playlist) => playlist.id == id)
          .coverPath,
      isNull,
    );
    await deleteImportedPlaylistCover(saved);
    expect(await copied.exists(), isFalse);
  });

  testWidgets('playlist detail shows the custom cover header', (tester) async {
    const saved = 'C:/app/playlist_covers/1.png';
    await container.read(playlistsProvider.future);
    final controller = container.read(playlistsProvider.notifier);
    final id = await controller.create('With cover');
    await controller.setCover(id, saved);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          locale: const Locale('ru'),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: PlaylistDetailScreen(playlistId: id),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    final cover = tester.widget<CoverArt>(
      find.byKey(const ValueKey('playlist_cover_header')),
    );
    expect(cover.filePath, saved);
    expect(find.text('Изменить обложку'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
