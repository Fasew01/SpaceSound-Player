import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:spacesound/core/i18n/generated/app_localizations.dart';
import 'package:spacesound/core/db/library_repository.dart';
import 'package:spacesound/core/providers/db_providers.dart';
import 'package:spacesound/features/library/presentation/playlist_cover.dart';
import 'package:spacesound/features/library/presentation/playlist_dialogs.dart';
import 'package:spacesound/shared/motion/spring_motion.dart';
import 'package:spacesound/shared/utils/track_count_format.dart';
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
    final tiles = <_LibraryTile>[
      _LibraryTile(kind: _TileKind.likes, count: likes.value?.length ?? 0),
      _LibraryTile(kind: _TileKind.history, count: history.value?.length ?? 0),
      const _LibraryTile(kind: _TileKind.create),
      for (final playlist in playlists.value ?? const <Playlist>[])
        _LibraryTile(kind: _TileKind.playlist, playlist: playlist),
    ];

    final desktop = MediaQuery.sizeOf(context).width >= 1200;
    return ScreenBody(
      title: l10n.navLibrary,
      showBackButton: false,
      child: GridView.builder(
        gridDelegate: SliverGridDelegateWithMaxCrossAxisExtent(
          maxCrossAxisExtent: 220,
          mainAxisSpacing: desktop ? 16 : 14,
          crossAxisSpacing: desktop ? 16 : 14,
          childAspectRatio: 0.92,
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
  final playlists = container.read(playlistsProvider.notifier);
  final name = await promptPlaylistName(context);
  if (name == null || name.trim().isEmpty) return;
  // The controller inserts the new playlist into the watched state directly,
  // so the tile appears on the next frame without a reload.
  await playlists.create(name.trim());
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
          icon: Icons.history_rounded,
          label: AppLocalizations.of(context).libraryHistory,
          count: tile.count,
          colors: const [Color(0xFF1F3A5F), Color(0xFF0B1E33)],
        ),
        _TileKind.create => _SimpleTileCard(
          icon: Icons.add_rounded,
          label: '+ ${AppLocalizations.of(context).plCreate}',
          colors: const [Color(0xFF2A2F45), Color(0xFF141826)],
        ),
        _TileKind.playlist => _PlaylistTileCard(playlist: tile.playlist),
      },
    );
  }
}

/// Shared card shell: rounded surface, cover preview on top, title and count
/// below with equal padding.
class _TileShell extends StatelessWidget {
  const _TileShell({required this.preview, required this.title, this.subtitle});

  final Widget preview;
  final String title;
  final String? subtitle;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return ClipRRect(
      borderRadius: BorderRadius.circular(20),
      child: ColoredBox(
        color: theme.colorScheme.surfaceContainerHigh,
        child: Padding(
          padding: const EdgeInsets.all(10),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(14),
                  child: preview,
                ),
              ),
              const SizedBox(height: 10),
              Text(
                title,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.titleSmall?.copyWith(
                  fontWeight: FontWeight.w700,
                  letterSpacing: 0.1,
                  height: 1.15,
                ),
              ),
              if (subtitle != null) ...[
                const SizedBox(height: 2),
                Text(
                  subtitle!,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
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
    final trackCount = formatTrackCount(count, languageCode: l10n.localeName);
    return _TileShell(
      title: l10n.libraryLikes,
      subtitle: trackCount,
      preview: Container(
        decoration: const BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [Color(0xFF8C5CFF), Color(0xFF3F51B5)],
          ),
        ),
        child: const Center(
          child: Icon(Icons.favorite_rounded, color: Colors.white, size: 44),
        ),
      ),
    );
  }
}

/// Simple card with an icon, a label and a track count.
class _SimpleTileCard extends StatelessWidget {
  const _SimpleTileCard({
    required this.icon,
    required this.label,
    this.count,
    this.colors = const [Color(0xFF23324D), Color(0xFF101827)],
  });

  final IconData icon;
  final String label;
  final int? count;
  final List<Color> colors;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final trackCount = count == null
        ? null
        : formatTrackCount(count!, languageCode: l10n.localeName);
    return _TileShell(
      title: label,
      subtitle: trackCount,
      preview: Container(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: colors,
          ),
        ),
        child: Center(
          child: Icon(
            icon,
            size: 42,
            color: Theme.of(context).colorScheme.primary,
          ),
        ),
      ),
    );
  }
}

/// Card for a user playlist: cover, name and count with pin and cover actions.
class _PlaylistTileCard extends ConsumerWidget {
  const _PlaylistTileCard({required this.playlist});

  final Playlist? playlist;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final item = playlist;
    if (item == null) return const SizedBox.shrink();
    final tracks = item.tracks;
    final coverUrl = tracks.isNotEmpty ? tracks.first.artworkUrl : null;
    final coverPath = item.coverPath;
    final hasCustomCover = coverPath != null && coverPath.isNotEmpty;
    final hasCover =
        hasCustomCover || (coverUrl != null && coverUrl.isNotEmpty);
    final l10n = AppLocalizations.of(context);
    final preview = Stack(
      fit: StackFit.expand,
      children: [
        if (hasCover)
          CoverArt(
            url: coverUrl,
            filePath: coverPath,
            artist: tracks.isEmpty ? null : tracks.first.artist,
            title: tracks.isEmpty ? null : tracks.first.title,
            radius: 0,
          )
        else
          Container(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [
                  Theme.of(context).colorScheme.primaryContainer,
                  Theme.of(context).colorScheme.surfaceContainer,
                ],
              ),
            ),
            child: Icon(
              Icons.queue_music_rounded,
              size: 44,
              color: Theme.of(context).colorScheme.primary,
            ),
          ),
        if (hasCover)
          DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [
                  Colors.black.withValues(alpha: 0.18),
                  Colors.transparent,
                  Colors.black.withValues(alpha: 0.38),
                ],
              ),
            ),
          ),
        Positioned(
          top: 4,
          left: 4,
          child: _CardIconButton(
            tooltip: l10n.plChangeCover,
            child: PopupMenuButton<String>(
              key: ValueKey('playlist_menu_${item.id}'),
              tooltip: l10n.plChangeCover,
              padding: EdgeInsets.zero,
              iconSize: 18,
              icon: const Icon(Icons.more_horiz_rounded, color: Colors.white),
              onSelected: (value) {
                if (value == 'cover') {
                  changePlaylistCover(context, ref, item);
                } else if (value == 'reset') {
                  resetPlaylistCover(context, ref, item);
                }
              },
              itemBuilder: (context) => [
                PopupMenuItem<String>(
                  value: 'cover',
                  child: Text(l10n.plChangeCover),
                ),
                if (hasCustomCover)
                  PopupMenuItem<String>(
                    value: 'reset',
                    child: Text(l10n.plResetCover),
                  ),
              ],
            ),
          ),
        ),
        Positioned(
          top: 4,
          right: 4,
          child: _CardIconButton(
            tooltip: item.isPinned ? l10n.plUnpin : l10n.plPin,
            child: IconButton(
              key: ValueKey('playlist_pin_${item.id}'),
              tooltip: item.isPinned ? l10n.plUnpin : l10n.plPin,
              padding: EdgeInsets.zero,
              constraints: const BoxConstraints.tightFor(width: 30, height: 30),
              iconSize: 18,
              icon: Icon(
                item.isPinned ? Icons.star_rounded : Icons.star_border_rounded,
                color: item.isPinned ? const Color(0xFFFFC857) : Colors.white,
              ),
              onPressed: () async {
                final ok = await ref
                    .read(playlistsProvider.notifier)
                    .togglePinned(item.id);
                if (!ok && context.mounted) {
                  ScaffoldMessenger.of(context)
                      .showSnackBar(SnackBar(content: Text(l10n.plPinLimit)));
                }
              },
            ),
          ),
        ),
      ],
    );
    return _TileShell(
      title: item.name,
      subtitle: formatTrackCount(tracks.length, languageCode: l10n.localeName),
      preview: preview,
    );
  }
}

class _CardIconButton extends StatelessWidget {
  const _CardIconButton({required this.child, required this.tooltip});

  final Widget child;
  final String tooltip;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.black.withValues(alpha: 0.45),
      shape: const CircleBorder(),
      clipBehavior: Clip.antiAlias,
      child: Tooltip(message: tooltip, child: child),
    );
  }
}
