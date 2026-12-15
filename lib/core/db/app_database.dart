import 'dart:io';

import 'package:drift/drift.dart';
import 'package:drift/native.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

part 'app_database.g.dart';

/// One playback event. Only ids are stored, never stream URLs (spec 4.6).
class HistoryEntries extends Table {
  /// Row id.
  IntColumn get id => integer().autoIncrement()();

  /// Source name, for example `soundcloud`.
  TextColumn get source => text()();

  /// Track id inside the source.
  TextColumn get sourceId => text()();

  /// Track title at the time of playback.
  TextColumn get title => text()();

  /// Artist at the time of playback.
  TextColumn get artist => text()();

  /// When the track was played.
  DateTimeColumn get playedAt => dateTime()();
}

/// Liked tracks.
class Likes extends Table {
  /// Source name.
  TextColumn get source => text()();

  /// Track id inside the source.
  TextColumn get sourceId => text()();

  /// Track title.
  TextColumn get title => text()();

  /// Artist.
  TextColumn get artist => text()();

  /// Square cover image URL, so the likes list keeps its artwork.
  TextColumn get artworkUrl => text().nullable()();

  /// When the track was liked.
  DateTimeColumn get likedAt => dateTime()();

  @override
  Set<Column<Object>> get primaryKey => {source, sourceId};
}

/// Cached lyrics for a track.
class LyricsCache extends Table {
  /// Source name.
  TextColumn get source => text()();

  /// Track id inside the source.
  TextColumn get sourceId => text()();

  /// Synced lyrics text, if any.
  TextColumn get synced => text().nullable()();

  /// Plain lyrics text, if any.
  TextColumn get plain => text().nullable()();

  /// When the cache row was written.
  DateTimeColumn get cachedAt => dateTime()();

  @override
  Set<Column<Object>> get primaryKey => {source, sourceId};
}

/// Saved play queue. Position 0 is the current track.
class QueueItems extends Table {
  /// Position in the queue.
  IntColumn get position => integer()();

  /// Source name.
  TextColumn get source => text()();

  /// Track id inside the source.
  TextColumn get sourceId => text()();

  /// Track title.
  TextColumn get title => text()();

  /// Artist.
  TextColumn get artist => text()();

  /// When the item was added.
  DateTimeColumn get addedAt => dateTime()();

  @override
  Set<Column<Object>> get primaryKey => {position};
}

/// User playlist: a named list of tracks.
class UserPlaylists extends Table {
  /// Row id.
  IntColumn get id => integer().autoIncrement()();

  /// Playlist name.
  TextColumn get name => text()();

  /// When the playlist was created.
  DateTimeColumn get createdAt => dateTime()();
}

/// Tracks inside a user playlist, in play order (position 0 is first).
class PlaylistTracks extends Table {
  /// Id of the parent playlist.
  IntColumn get playlistId => integer()();

  /// Position in the playlist, 0 is first.
  IntColumn get position => integer()();

  /// Source name, for example `soundcloud`.
  TextColumn get source => text()();

  /// Track id inside the source.
  TextColumn get sourceId => text()();

  /// Track title at the time it was added.
  TextColumn get title => text()();

  /// Artist at the time it was added.
  TextColumn get artist => text()();

  /// Square cover image URL, when the track has one.
  TextColumn get artworkUrl => text().nullable()();

  @override
  Set<Column<Object>> get primaryKey => {playlistId, position};
}

/// Local database: history, likes and the play queue (spec 17, step 5).
@DriftDatabase(
  tables: [
    HistoryEntries,
    Likes,
    QueueItems,
    LyricsCache,
    UserPlaylists,
    PlaylistTracks,
  ],
)
class AppDatabase extends _$AppDatabase {
  /// Creates the database on top of an existing executor.
  AppDatabase(super.executor);

  /// Opens the database file in the app support folder.
  AppDatabase.openFile(File file)
    : super(NativeDatabase.createInBackground(file));

  @override
  int get schemaVersion => 4;

  @override
  MigrationStrategy get migration => MigrationStrategy(
    onCreate: (migrator) => migrator.createAll(),
    onUpgrade: (migrator, from, to) async {
      if (from < 1) {
        await migrator.createAll();
      }
      if (from < 2) {
        await migrator.createTable(lyricsCache);
      }
      if (from < 3) {
        await migrator.addColumn(likes, likes.artworkUrl);
      }
      if (from < 4) {
        await migrator.createTable(userPlaylists);
        await migrator.createTable(playlistTracks);
      }
    },
    beforeOpen: (details) async {
      await customStatement('PRAGMA foreign_keys = ON');
    },
  );
}

/// Path of the database file inside the app support folder.
Future<File> defaultDatabaseFile() async {
  final dir = await getApplicationSupportDirectory();
  await dir.create(recursive: true);
  return File(p.join(dir.path, 'spacesound.sqlite'));
}
