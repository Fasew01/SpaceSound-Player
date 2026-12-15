import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:spacesound/core/db/app_database.dart';
import 'package:spacesound/core/db/library_repository.dart';
import 'package:spacesound/core/providers/network_providers.dart';

/// Local database. Must be overridden in `main()`.
final databaseProvider = Provider<AppDatabase>(
  (ref) => throw StateError('databaseProvider is not overridden'),
);

/// Playback history storage.
final historyRepositoryProvider = Provider<HistoryRepository>(
  (ref) => HistoryRepository(ref.watch(databaseProvider)),
);

/// Likes storage.
final likesRepositoryProvider = Provider<LikesRepository>(
  (ref) => LikesRepository(ref.watch(databaseProvider)),
);

/// Saved queue storage.
final queueRepositoryProvider = Provider<QueueRepository>(
  (ref) => QueueRepository(ref.watch(databaseProvider)),
);

/// User playlist storage.
final playlistRepositoryProvider = Provider<PlaylistRepository>(
  (ref) => PlaylistRepository(ref.watch(databaseProvider)),
);

/// Recent playback events, newest first.
final recentHistoryProvider = FutureProvider<List<HistoryEntry>>(
  (ref) => ref.watch(historyRepositoryProvider).recent(),
);

/// Liked tracks, newest first.
final likesProvider = FutureProvider<List<Like>>(
  (ref) => ref.watch(likesRepositoryProvider).all(),
);

/// User playlists, newest first.
final playlistsProvider = FutureProvider<List<Playlist>>(
  (ref) => ref.watch(playlistRepositoryProvider).all(),
);

/// Likes with artwork for the library list.
///
/// Old rows have no cover. This provider fills them from SoundCloud once and
/// writes the URL back, so the next load is instant and works offline.
final likesWithArtworkProvider = FutureProvider<List<Like>>((ref) async {
  final repository = ref.watch(likesRepositoryProvider);
  final rows = await repository.all();
  final missing = [
    for (final row in rows)
      if ((row.artworkUrl ?? '').isEmpty) row,
  ];
  if (missing.isEmpty) return rows;
  final client = ref.watch(soundCloudClientProvider);
  var changed = false;
  for (final row in missing) {
    try {
      final track = await client.fetchTrack(row.sourceId);
      final artwork = track.artworkUrl;
      if (artwork != null && artwork.isNotEmpty) {
        await repository.setArtwork(row.source, row.sourceId, artwork);
        changed = true;
      }
    } catch (_) {
      // The track may be gone; the list still works without a cover.
    }
  }
  return changed ? repository.all() : rows;
});
