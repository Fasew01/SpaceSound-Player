import 'package:drift/drift.dart';
import 'package:spacesound/core/audio/audio_engine.dart';
import 'package:spacesound/core/db/app_database.dart';
import 'package:spacesound/features/sources/models/source_track.dart';

/// Playback history.
final class HistoryRepository {
  /// Creates the repository.
  HistoryRepository(this._db);

  final AppDatabase _db;

  /// Adds one playback event.
  Future<void> record(SourceTrack track, {DateTime? at}) => _db
      .into(_db.historyEntries)
      .insert(
        HistoryEntriesCompanion.insert(
          source: track.source,
          sourceId: track.id,
          title: track.title,
          artist: track.artist,
          playedAt: at ?? DateTime.now(),
        ),
      );

  /// Newest events first.
  Future<List<HistoryEntry>> recent({int limit = 50}) =>
      (_db.select(_db.historyEntries)
            ..orderBy([(table) => OrderingTerm.desc(table.playedAt)])
            ..limit(limit))
          .get();

  /// Removes the whole history.
  Future<void> clear() => _db.delete(_db.historyEntries).go();
}

/// Liked tracks.
final class LikesRepository {
  /// Creates the repository.
  LikesRepository(this._db);

  final AppDatabase _db;

  /// Adds the track to likes or removes it. Returns the new state.
  Future<bool> toggle(SourceTrack track) async {
    final liked = await isLiked(track.ref);
    if (liked) {
      await (_db.delete(_db.likes)..where(
            (row) =>
                row.source.equals(track.source) & row.sourceId.equals(track.id),
          ))
          .go();
      return false;
    }
    await _db
        .into(_db.likes)
        .insert(
          LikesCompanion.insert(
            source: track.source,
            sourceId: track.id,
            title: track.title,
            artist: track.artist,
            artworkUrl: Value(track.artworkUrl),
            likedAt: DateTime.now(),
          ),
        );
    return true;
  }

  /// Stores the cover URL of an old like that was saved without artwork.
  Future<void> setArtwork(String source, String sourceId, String url) =>
      (_db.update(_db.likes)..where(
            (row) => row.source.equals(source) & row.sourceId.equals(sourceId),
          ))
          .write(LikesCompanion(artworkUrl: Value(url)));

  /// `true` when the track is liked.
  Future<bool> isLiked(TrackRef ref) async {
    final row =
        await (_db.select(_db.likes)
              ..where(
                (row) =>
                    row.source.equals(ref.source) &
                    row.sourceId.equals(ref.sourceId),
              )
              ..limit(1))
            .getSingleOrNull();
    return row != null;
  }

  /// Newest likes first.
  Future<List<Like>> all() => (_db.select(
    _db.likes,
  )..orderBy([(table) => OrderingTerm.desc(table.likedAt)])).get();
}

/// Saved play queue.
final class QueueRepository {
  /// Creates the repository.
  QueueRepository(this._db);

  final AppDatabase _db;

  /// Replaces the saved queue with [tracks].
  Future<void> save(List<SourceTrack> tracks) => _db.transaction(() async {
    await _db.delete(_db.queueItems).go();
    await _db.batch((batch) {
      batch.insertAll(_db.queueItems, [
        for (var index = 0; index < tracks.length; index++)
          QueueItemsCompanion.insert(
            position: Value(index),
            source: tracks[index].source,
            sourceId: tracks[index].id,
            title: tracks[index].title,
            artist: tracks[index].artist,
            addedAt: DateTime.now(),
          ),
      ]);
    });
  });

  /// Saved queue in play order.
  Future<List<QueueItem>> load() => (_db.select(
    _db.queueItems,
  )..orderBy([(table) => OrderingTerm.asc(table.position)])).get();

  /// Empties the saved queue.
  Future<void> clear() => _db.delete(_db.queueItems).go();
}

/// A user playlist with its tracks.
class Playlist {
  /// Creates a playlist.
  const Playlist({
    required this.id,
    required this.name,
    required this.createdAt,
    required this.tracks,
  });

  /// Playlist id.
  final int id;

  /// Playlist name.
  final String name;

  /// When the playlist was created.
  final DateTime createdAt;

  /// Tracks in play order.
  final List<SourceTrack> tracks;
}

/// User playlists: create, rename, delete and manage tracks.
///
/// Tracks are stored like in the queue: only ids are kept, never stream URLs.
final class PlaylistRepository {
  /// Creates the repository.
  PlaylistRepository(this._db);

  final AppDatabase _db;

  /// Creates a playlist with [name] and returns its id.
  Future<int> create(String name) async {
    return _db
        .into(_db.userPlaylists)
        .insert(
          UserPlaylistsCompanion.insert(name: name, createdAt: DateTime.now()),
        );
  }

  /// Renames the playlist [id].
  Future<void> rename(int id, String name) async {
    await (_db.update(_db.userPlaylists)..where((row) => row.id.equals(id)))
        .write(UserPlaylistsCompanion(name: Value(name)));
  }

  /// Deletes the playlist and its tracks.
  Future<void> remove(int id) async {
    await _db.transaction(() async {
      await (_db.delete(
        _db.playlistTracks,
      )..where((row) => row.playlistId.equals(id))).go();
      await (_db.delete(
        _db.userPlaylists,
      )..where((row) => row.id.equals(id))).go();
    });
  }

  /// `true` when [track] is already in the playlist.
  Future<bool> contains(int playlistId, SourceTrack track) async {
    final tracks = await tracksOf(playlistId);
    for (final t in tracks) {
      if (t.source == track.source && t.id == track.id) return true;
    }
    return false;
  }

  /// Adds [track] to the end of the playlist unless it is already there.
  Future<void> addTrack(int playlistId, SourceTrack track) async {
    if (await contains(playlistId, track)) return;
    final tracks = await tracksOf(playlistId);
    await _db
        .into(_db.playlistTracks)
        .insert(
          PlaylistTracksCompanion.insert(
            playlistId: playlistId,
            position: tracks.length,
            source: track.source,
            sourceId: track.id,
            title: track.title,
            artist: track.artist,
            artworkUrl: Value(track.artworkUrl),
          ),
        );
  }

  /// Removes [track] from the playlist.
  Future<void> removeTrack(int playlistId, SourceTrack track) async {
    await (_db.delete(_db.playlistTracks)..where(
          (row) =>
              row.playlistId.equals(playlistId) &
              row.source.equals(track.source) &
              row.sourceId.equals(track.id),
        ))
        .go();
  }

  /// Playlist with its tracks.
  Future<Playlist> get(int id) async {
    final rows = await (_db.select(
      _db.userPlaylists,
    )..where((row) => row.id.equals(id))).get();
    if (rows.isEmpty) throw StateError('Playlist $id not found');
    return Playlist(
      id: rows.first.id,
      name: rows.first.name,
      createdAt: rows.first.createdAt,
      tracks: await tracksOf(id),
    );
  }

  /// All playlists, newest first.
  Future<List<Playlist>> all() async {
    final rows = await (_db.select(
      _db.userPlaylists,
    )..orderBy([(table) => OrderingTerm.desc(table.id)])).get();
    final result = <Playlist>[];
    for (final row in rows) {
      result.add(
        Playlist(
          id: row.id,
          name: row.name,
          createdAt: row.createdAt,
          tracks: await tracksOf(row.id),
        ),
      );
    }
    return result;
  }

  /// Tracks of the playlist in play order.
  Future<List<SourceTrack>> tracksOf(int playlistId) async {
    final rows = await (_db.select(
      _db.playlistTracks,
    )..where((row) => row.playlistId.equals(playlistId))).get();
    return [
      for (final row in rows)
        SourceTrack(
          source: row.source,
          id: row.sourceId,
          title: row.title,
          artist: row.artist,
          artworkUrl: row.artworkUrl,
        ),
    ];
  }
}
