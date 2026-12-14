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
