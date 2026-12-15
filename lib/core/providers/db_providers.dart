import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:spacesound/core/db/app_database.dart';
import 'package:spacesound/core/db/library_repository.dart';
import 'package:spacesound/core/providers/network_providers.dart';
import 'package:spacesound/features/sources/models/source_track.dart';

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
///
/// An [AsyncNotifier] keeps the grid in sync: a new playlist enters the state
/// directly after `create`, so its tile draws on the next frame without a
/// screen reload. Other screens still refresh it with `ref.invalidate`.
final playlistsProvider =
    AsyncNotifierProvider<PlaylistsController, List<Playlist>>(
      PlaylistsController.new,
    );

/// Builds and updates the user playlist list.
final class PlaylistsController extends AsyncNotifier<List<Playlist>> {
  @override
  Future<List<Playlist>> build() => ref.watch(playlistRepositoryProvider).all();

  /// Creates a playlist with [name] and adds its tile to the list at once.
  Future<int> create(String name) async {
    final repository = ref.read(playlistRepositoryProvider);
    final id = await repository.create(name);
    final created = Playlist(
      id: id,
      name: name,
      createdAt: DateTime.now(),
      tracks: const <SourceTrack>[],
    );
    final current = state.value ?? const <Playlist>[];
    state = AsyncData(<Playlist>[created, ...current]);
    return id;
  }
}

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
