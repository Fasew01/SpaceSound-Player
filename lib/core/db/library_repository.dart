import 'package:drift/drift.dart';
import 'package:spacesound/core/audio/audio_engine.dart';
import 'package:spacesound/core/db/app_database.dart';
import 'package:spacesound/features/my_space/domain/track_fingerprint.dart';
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

  /// Removes every history row of one track (used when it failed to play).
  Future<void> remove(String source, String sourceId) =>
      (_db.delete(_db.historyEntries)..where(
            (row) => row.source.equals(source) & row.sourceId.equals(sourceId),
          ))
          .go();

  /// Removes the whole history.
  Future<void> clear() => _db.delete(_db.historyEntries).go();
}

/// Liked tracks.
final class LikesRepository {
  /// Creates the repository.
  LikesRepository(this._db);

  final AppDatabase _db;

  static String _likeKey(String title, String artist) =>
      '${normalizeForMatch(title)}|${normalizeForMatch(artist)}';

  Future<List<Like>> _matchingLikes(SourceTrack track) async {
    final rows = await _db.select(_db.likes).get();
    final wanted = _likeKey(track.title, track.artist);
    return [
      for (final row in rows)
        if ((row.source == track.source && row.sourceId == track.id) ||
            _likeKey(row.title, row.artist) == wanted)
          row,
    ];
  }

  /// Adds the track to likes or removes it. Returns the new state.
  ///
  /// Matching is done by source id and by the normalized `title + artist`
  /// key, so old likes saved with lower-case text or another id are treated
  /// as the same track and any duplicates are cleaned up on toggle.
  Future<bool> toggle(SourceTrack track) async {
    final matches = await _matchingLikes(track);
    if (matches.isNotEmpty) {
      for (final row in matches) {
        await (_db.delete(_db.likes)..where(
              (like) =>
                  like.source.equals(row.source) &
                  like.sourceId.equals(row.sourceId),
            ))
            .go();
      }
      return false;
    }
    // A like removes any dislike of the same track and its reuploads.
    final fingerprints = trackFingerprints(track);
    await (_db.delete(_db.dislikes)..where(
          (row) =>
              (row.source.equals(track.source) &
                  row.sourceId.equals(track.id)) |
              row.fingerprint.isIn(fingerprints),
        ))
        .go();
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
  ///
  /// When [title] and [artist] are given, a like with the same normalized
  /// `title + artist` key also counts even if its id differs.
  Future<bool> isLiked(TrackRef ref, {String? title, String? artist}) async {
    if (title == null || artist == null) {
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
    final rows = await _db.select(_db.likes).get();
    final wanted = _likeKey(title, artist);
    return rows.any(
      (row) =>
          (row.source == ref.source && row.sourceId == ref.sourceId) ||
          _likeKey(row.title, row.artist) == wanted,
    );
  }

  /// `true` when [track] is liked by id or normalized title + artist.
  Future<bool> isTrackLiked(SourceTrack track) =>
      isLiked(track.ref, title: track.title, artist: track.artist);

  /// Newest likes first.
  Future<List<Like>> all() => (_db.select(
    _db.likes,
  )..orderBy([(table) => OrderingTerm.desc(table.likedAt)])).get();
}

/// Disliked tracks.
final class DislikesRepository {
  /// Creates the repository.
  DislikesRepository(this._db);

  final AppDatabase _db;

  /// Adds [track] to dislikes and removes any like of the same recording.
  Future<void> add(SourceTrack track, {DateTime? at}) async {
    final fingerprints = trackFingerprints(track);
    // A dislike clears the like of the same track and its reuploads.
    final likes = await _db.select(_db.likes).get();
    for (final like in likes) {
      final sameId = like.source == track.source && like.sourceId == track.id;
      final sameFingerprint = fingerprints.contains(
        fingerprintOf(like.artist, like.title),
      );
      if (sameId || sameFingerprint) {
        await (_db.delete(_db.likes)..where(
              (row) =>
                  row.source.equals(like.source) &
                  row.sourceId.equals(like.sourceId),
            ))
            .go();
      }
    }
    await _db
        .into(_db.dislikes)
        .insertOnConflictUpdate(
          DislikesCompanion.insert(
            source: track.source,
            sourceId: track.id,
            title: track.title,
            artist: track.artist,
            artworkUrl: Value(track.artworkUrl),
            fingerprint: trackFingerprint(track),
            genre: Value(track.genre),
            tags: Value(track.tags.isEmpty ? null : track.tags.join(',')),
            dislikedAt: at ?? DateTime.now(),
          ),
        );
  }

  /// Removes [track] and its reuploads from dislikes.
  Future<void> remove(SourceTrack track) async {
    final fingerprints = trackFingerprints(track);
    await (_db.delete(_db.dislikes)..where(
          (row) =>
              (row.source.equals(track.source) &
                  row.sourceId.equals(track.id)) |
              row.fingerprint.isIn(fingerprints),
        ))
        .go();
  }

  /// Adds or removes the dislike. Returns the new state.
  Future<bool> toggle(SourceTrack track) async {
    if (await isDisliked(track)) {
      await remove(track);
      return false;
    }
    await add(track);
    return true;
  }

  /// `true` when [track] or one of its reuploads is disliked.
  Future<bool> isDisliked(SourceTrack track) async {
    final fingerprints = trackFingerprints(track);
    final rows = await _db.select(_db.dislikes).get();
    for (final row in rows) {
      if (row.source == track.source && row.sourceId == track.id) return true;
      if (fingerprints.contains(row.fingerprint)) return true;
    }
    return false;
  }

  /// All dislikes, newest first.
  Future<List<Dislike>> all() => (_db.select(
    _db.dislikes,
  )..orderBy([(table) => OrderingTerm.desc(table.dislikedAt)])).get();
}

/// Liked artists.
final class LikedArtistsRepository {
  /// Creates the repository.
  LikedArtistsRepository(this._db);

  final AppDatabase _db;

  static String _keyOf(String name) => favoriteArtistKey(name);

  static Set<String> _keysOf(String name) =>
      <String>{favoriteArtistKey(name), normalizeForMatch(name)}..remove('');

  /// Adds or removes the artist like and clears a dislike of the same artist.
  /// Returns the new state.
  Future<bool> toggle(String name) async {
    if (await isLiked(name)) {
      await remove(name);
      return false;
    }
    final key = _keyOf(name);
    final display = name.trim();
    if (key.isEmpty || display.isEmpty) return false;
    await (_db.delete(
      _db.dislikedArtists,
    )..where((row) => row.key.isIn(_keysOf(name)))).go();
    await (_db.delete(
      _db.likedArtists,
    )..where((row) => row.key.isIn(_keysOf(name)))).go();
    await _db
        .into(_db.likedArtists)
        .insertOnConflictUpdate(
          LikedArtistsCompanion.insert(
            key: key,
            name: display,
            likedAt: DateTime.now(),
          ),
        );
    return true;
  }

  /// Adds the artist like without toggling it off when it already exists.
  Future<void> add(String name) async {
    final key = _keyOf(name);
    final display = name.trim();
    if (key.isEmpty || display.isEmpty || await isLiked(name)) return;
    await (_db.delete(
      _db.dislikedArtists,
    )..where((row) => row.key.isIn(_keysOf(name)))).go();
    await _db
        .into(_db.likedArtists)
        .insertOnConflictUpdate(
          LikedArtistsCompanion.insert(
            key: key,
            name: display,
            likedAt: DateTime.now(),
          ),
        );
  }

  /// Removes the artist like.
  Future<void> remove(String name) async {
    final keys = _keysOf(name);
    if (keys.isEmpty) return;
    await (_db.delete(
      _db.likedArtists,
    )..where((row) => row.key.isIn(keys))).go();
  }

  /// `true` when [name] is a liked artist.
  Future<bool> isLiked(String name) async {
    final keys = _keysOf(name);
    if (keys.isEmpty) return false;
    final row =
        await (_db.select(_db.likedArtists)
              ..where((row) => row.key.isIn(keys))
              ..limit(1))
            .getSingleOrNull();
    return row != null;
  }

  /// Newest likes first.
  Future<List<LikedArtist>> all() => (_db.select(
    _db.likedArtists,
  )..orderBy([(table) => OrderingTerm.desc(table.likedAt)])).get();
}

/// Disliked artists: all their tracks are filtered out of recommendations.
final class DislikedArtistsRepository {
  /// Creates the repository.
  DislikedArtistsRepository(this._db);

  final AppDatabase _db;

  static String _keyOf(String name) => favoriteArtistKey(name);

  static Set<String> _keysOf(String name) =>
      <String>{favoriteArtistKey(name), normalizeForMatch(name)}..remove('');

  /// Adds or removes the artist dislike and clears a like of the same artist.
  /// Returns the new state.
  Future<bool> toggle(String name) async {
    if (await isDisliked(name)) {
      await remove(name);
      return false;
    }
    final key = _keyOf(name);
    final display = name.trim();
    if (key.isEmpty || display.isEmpty) return false;
    await (_db.delete(
      _db.likedArtists,
    )..where((row) => row.key.isIn(_keysOf(name)))).go();
    await (_db.delete(
      _db.dislikedArtists,
    )..where((row) => row.key.isIn(_keysOf(name)))).go();
    await _db
        .into(_db.dislikedArtists)
        .insertOnConflictUpdate(
          DislikedArtistsCompanion.insert(
            key: key,
            name: display,
            dislikedAt: DateTime.now(),
          ),
        );
    return true;
  }

  /// Removes the artist dislike.
  Future<void> remove(String name) async {
    final keys = _keysOf(name);
    if (keys.isEmpty) return;
    await (_db.delete(
      _db.dislikedArtists,
    )..where((row) => row.key.isIn(keys))).go();
  }

  /// `true` when [name] is a disliked artist.
  Future<bool> isDisliked(String name) async {
    final keys = _keysOf(name);
    if (keys.isEmpty) return false;
    final row =
        await (_db.select(_db.dislikedArtists)
              ..where((row) => row.key.isIn(keys))
              ..limit(1))
            .getSingleOrNull();
    return row != null;
  }

  /// Newest dislikes first.
  Future<List<DislikedArtist>> all() => (_db.select(
    _db.dislikedArtists,
  )..orderBy([(table) => OrderingTerm.desc(table.dislikedAt)])).get();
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
    this.pinnedOrder,
    this.coverPath,
  });

  /// Playlist id.
  final int id;

  /// Playlist name.
  final String name;

  /// When the playlist was created.
  final DateTime createdAt;

  /// Tracks in play order.
  final List<SourceTrack> tracks;

  /// Home pin order (0..2), or `null` when not pinned.
  final int? pinnedOrder;

  /// Local path of the custom cover image, when set.
  final String? coverPath;

  /// `true` when the playlist is pinned to the home screen.
  bool get isPinned => pinnedOrder != null;

  /// Copy with updated metadata.
  Playlist copyWith({
    String? name,
    List<SourceTrack>? tracks,
    int? pinnedOrder,
    bool clearPinned = false,
    String? coverPath,
    bool clearCover = false,
  }) {
    return Playlist(
      id: id,
      name: name ?? this.name,
      createdAt: createdAt,
      tracks: tracks ?? this.tracks,
      pinnedOrder: clearPinned ? null : (pinnedOrder ?? this.pinnedOrder),
      coverPath: clearCover ? null : (coverPath ?? this.coverPath),
    );
  }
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
    final row = rows.first;
    return Playlist(
      id: row.id,
      name: row.name,
      createdAt: row.createdAt,
      tracks: await tracksOf(id),
      pinnedOrder: row.pinnedOrder,
      coverPath: row.coverPath,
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
          pinnedOrder: row.pinnedOrder,
          coverPath: row.coverPath,
        ),
      );
    }
    return result;
  }

  /// Sets or clears the home pin order of the playlist [id].
  Future<void> setPinnedOrder(int id, int? order) async {
    await (_db.update(_db.userPlaylists)..where((row) => row.id.equals(id)))
        .write(UserPlaylistsCompanion(pinnedOrder: Value(order)));
  }

  /// Sets or clears the custom cover path of the playlist [id].
  Future<void> setCoverPath(int id, String? path) async {
    await (_db.update(_db.userPlaylists)..where((row) => row.id.equals(id)))
        .write(UserPlaylistsCompanion(coverPath: Value(path)));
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
