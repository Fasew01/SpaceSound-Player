import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:spacesound/core/i18n/generated/app_localizations.dart';
import 'package:spacesound/core/db/library_repository.dart';
import 'package:spacesound/features/sources/models/source_track.dart';
import 'package:spacesound/core/providers/db_providers.dart';
import 'package:spacesound/features/library/presentation/playlist_dialogs.dart';
import 'package:spacesound/shared/motion/spring_motion.dart';
import 'package:spacesound/shared/widgets/cover_art.dart';
import 'package:spacesound/shared/widgets/screen_body.dart';

/// Library tab: likes, history and user playlists in a tile grid.
class LibraryScreen extends ConsumerWidget {
  /// Creates the library tab.
  const LibraryScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final likes = ref.watch(likesWithArtworkProvider);
    final history = ref.watch(recentHistoryProvider);
    final playlists = ref.watch(playlistsProvider);
    final wide = MediaQuery.sizeOf(context).width > 800;

    final tiles = <_LibraryTile>[
      _LibraryTile(kind: _TileKind.likes, count: likes.value?.length ?? 0),
      _LibraryTile(kind: _TileKind.history, count: history.value?.length ?? 0),
      const _LibraryTile(kind: _TileKind.create),
      for (final playlist in playlists.value ?? const <Playlist>[])
        _LibraryTile(kind: _TileKind.playlist, playlist: playlist),
    ];

    return ScreenBody(
      title: l10n.navLibrary,
      child: GridView.builder(
        gridDelegate: SliverGridDelegateWithMaxCrossAxisExtent(
          maxCrossAxisExtent: wide ? 300 : 180,
          mainAxisSpacing: 12,
          crossAxisSpacing: 12,
          childAspectRatio: 0.85,
        ),
        itemCount: tiles.length,
        itemBuilder: (context, index) => _LibraryTileCard(tile: tiles[index]),
      ),
    );
  }
}

enum _TileKind { likes, history, create, playlist }

class _LibraryTile {
  const _LibraryTile({required this.kind, this.playlist, this.count = 0});

  final _TileKind kind;
  final Playlist? playlist;
  final int count;
}

/// Opens the detail screen of the tapped tile, or the create dialog for the
/// create tile.
void _openTile(BuildContext context, _LibraryTile tile) {
  switch (tile.kind) {
    case _TileKind.likes:
      context.push('/library/likes');
    case _TileKind.history:
      context.push('/library/history');
    case _TileKind.create:
      _createPlaylist(context);
    case _TileKind.playlist:
      if (tile.playlist != null) {
        context.push('/library/playlists/${tile.playlist!.id}');
      }
  }
}

/// Opens a dialog that creates a playlist with the given name.
Future<void> _createPlaylist(BuildContext context) async {
  final container = ProviderScope.containerOf(context, listen: false);
  final repository = container.read(playlistRepositoryProvider);
  final name = await promptPlaylistName(context);
  if (name == null || name.trim().isEmpty) return;
  await repository.create(name.trim());
}

/// One tile of the library grid.
class _LibraryTileCard extends StatelessWidget {
  const _LibraryTileCard({required this.tile});

  final _LibraryTile tile;

  @override
  Widget build(BuildContext context) {
    return SpringTap(
      onTap: () => _openTile(context, tile),
      child: switch (tile.kind) {
        _TileKind.likes => _LikesTileCard(count: tile.count),
        _TileKind.history => _SimpleTileCard(
          icon: Icons.history,
          label: AppLocalizations.of(context).libraryHistory,
          count: tile.count,
        ),
        _TileKind.create => _SimpleTileCard(
          icon: Icons.add,
          label: '+ ${AppLocalizations.of(context).plCreate}',
        ),
        _TileKind.playlist => _PlaylistTileCard(playlist: tile.playlist),
      },
    );
  }
}

/// Gradient card for the likes tile.
class _LikesTileCard extends StatelessWidget {
  const _LikesTileCard({required this.count});

  final int count;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return Container(
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [Color(0xFF7C4DFF), Color(0xFF3F51B5)],
        ),
      ),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            const Icon(Icons.favorite, color: Colors.white, size: 28),
            const SizedBox(height: 8),
            Text(
              l10n.libraryLikes,
              style: const TextStyle(
                color: Colors.white,
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(height: 4),
            Text(
              '$count',
              style: TextStyle(color: Colors.white.withValues(alpha: 0.85)),
            ),
          ],
        ),
      ),
    );
  }
}

/// Simple card with an icon, a label and a track count.
class _SimpleTileCard extends StatelessWidget {
  const _SimpleTileCard({required this.icon, required this.label, this.count});

  final IconData icon;
  final String label;
  final int? count;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Theme.of(context).colorScheme.surfaceContainerHigh,
        borderRadius: BorderRadius.circular(16),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(icon, size: 28),
          const SizedBox(height: 8),
          Text(label, maxLines: 1, overflow: TextOverflow.ellipsis),
          if (count != null) ...[const SizedBox(height: 4), Text('$count')],
        ],
      ),
    );
  }
}

/// Card for a user playlist: cover from the first track, name and count.
class _PlaylistTileCard extends StatelessWidget {
  const _PlaylistTileCard({required this.playlist});

  final Playlist? playlist;

  @override
  Widget build(BuildContext context) {
    final tracks = playlist?.tracks ?? const <SourceTrack>[];
    final coverUrl = tracks.isNotEmpty ? tracks.first.artworkUrl : null;
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: Theme.of(context).colorScheme.surfaceContainerHigh,
        borderRadius: BorderRadius.circular(16),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          CoverArt(url: coverUrl, size: 64, radius: 12),
          const SizedBox(height: 8),
          Text(
            playlist?.name ?? '',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: Theme.of(context).textTheme.titleSmall,
          ),
          Text('${tracks.length}'),
        ],
      ),
    );
  }
}
