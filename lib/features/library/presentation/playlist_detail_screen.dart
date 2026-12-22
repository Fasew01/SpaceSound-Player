import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:spacesound/core/i18n/generated/app_localizations.dart';
import 'package:spacesound/core/db/library_repository.dart';
import 'package:spacesound/core/providers/db_providers.dart';
import 'package:spacesound/features/library/presentation/playlist_cover.dart';
import 'package:spacesound/features/library/presentation/playlist_dialogs.dart';
import 'package:spacesound/features/player/playback_controller.dart';
import 'package:spacesound/features/sources/models/source_track.dart';
import 'package:spacesound/shared/utils/track_count_format.dart';
import 'package:spacesound/shared/widgets/artist_link.dart';
import 'package:spacesound/shared/widgets/cover_art.dart';
import 'package:spacesound/shared/widgets/dialog_constraints.dart';
import 'package:spacesound/shared/widgets/marquee_text.dart';

/// Detail screen for a user playlist: cover, tracks in queue format, play
/// all, pin, cover, rename, delete and remove track actions.
class PlaylistDetailScreen extends ConsumerWidget {
  /// Creates the screen for the playlist with [playlistId].
  const PlaylistDetailScreen({super.key, required this.playlistId});

  /// Id of the playlist.
  final int playlistId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final playlists = ref.watch(playlistsProvider);
    final playlist = playlists.value
        ?.where((p) => p.id == playlistId)
        .firstOrNull;
    if (playlist == null) {
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
    }
    final coverPath = playlist.coverPath;
    final hasCustomCover = coverPath != null && coverPath.isNotEmpty;
    final firstArtwork = playlist.tracks.isNotEmpty
        ? playlist.tracks.first.artworkUrl
        : null;
    return Scaffold(
      appBar: AppBar(
        title: MarqueeText(
          playlist.name,
          key: const ValueKey('playlist_detail_title'),
          textAlign: TextAlign.left,
          style: Theme.of(context).textTheme.titleMedium
              ?.copyWith(fontWeight: FontWeight.w700),
        ),
        actions: [
          IconButton(
            key: ValueKey('playlist_detail_pin_$playlistId'),
            tooltip: playlist.isPinned ? l10n.plUnpin : l10n.plPin,
            icon: Icon(
              playlist.isPinned
                  ? Icons.star_rounded
                  : Icons.star_border_rounded,
              color: playlist.isPinned ? const Color(0xFFFFC857) : null,
            ),
            onPressed: () async {
              final ok = await ref
                  .read(playlistsProvider.notifier)
                  .togglePinned(playlist.id);
              if (!ok && context.mounted) {
                ScaffoldMessenger.of(context)
                    .showSnackBar(SnackBar(content: Text(l10n.plPinLimit)));
              }
            },
          ),
          PopupMenuButton<String>(
            key: ValueKey('playlist_detail_menu_$playlistId'),
            tooltip: l10n.plChangeCover,
            onSelected: (value) async {
              switch (value) {
                case 'cover':
                  await changePlaylistCover(context, ref, playlist);
                case 'reset':
                  await resetPlaylistCover(context, ref, playlist);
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
          IconButton(
            tooltip: l10n.plRename,
            icon: const Icon(Icons.edit),
            onPressed: () => _renamePlaylist(context, ref, playlist),
          ),
          IconButton(
            tooltip: l10n.plDelete,
            icon: const Icon(Icons.delete),
            onPressed: () => _confirmDeletePlaylist(context, ref, playlist),
          ),
          TextButton(
            onPressed: playlist.tracks.isEmpty
                ? null
                : () {
                    ref
                        .read(playbackProvider.notifier)
                        .playAll(playlist.tracks);
                    context.push('/player');
                  },
            child: Text(l10n.plListenAll),
          ),
        ],
      ),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 1440),
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 12, 20, 8),
                child: Row(
                  children: [
                    ClipRRect(
                      borderRadius: BorderRadius.circular(16),
                      child: SizedBox.square(
                        dimension: 108,
                        child: CoverArt(
                          key: const ValueKey('playlist_cover_header'),
                          url: firstArtwork,
                          filePath: coverPath,
                          artist: playlist.tracks.isEmpty
                              ? null
                              : playlist.tracks.first.artist,
                          title: playlist.tracks.isEmpty
                              ? null
                              : playlist.tracks.first.title,
                          radius: 0,
                        ),
                      ),
                    ),
                    const SizedBox(width: 16),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            playlist.name,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: Theme.of(context).textTheme.titleLarge
                                ?.copyWith(fontWeight: FontWeight.w800),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            formatTrackCount(
                              playlist.tracks.length,
                              languageCode: l10n.localeName,
                            ),
                            style: Theme.of(context).textTheme.bodyMedium
                                ?.copyWith(
                                  color: Theme.of(context)
                                      .colorScheme
                                      .onSurfaceVariant,
                                ),
                          ),
                          const SizedBox(height: 8),
                          OutlinedButton.icon(
                            onPressed: () =>
                                changePlaylistCover(context, ref, playlist),
                            icon: const Icon(Icons.image_outlined, size: 16),
                            label: Text(l10n.plChangeCover),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              Expanded(
                child: playlist.tracks.isEmpty
                    ? Center(child: Text(l10n.plEmpty))
                    : ListView.builder(
                        itemCount: playlist.tracks.length,
                        itemBuilder: (context, index) {
                          final track = playlist.tracks[index];
                          return ListTile(
                            leading: CoverArt(
                              url: track.artworkUrl,
                              artist: track.artist,
                              title: track.title,
                              size: 44,
                              radius: 8,
                            ),
                            title: Text(
                              track.title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                            subtitle: ArtistLink(artist: track.artist),
                            trailing: IconButton(
                              tooltip: l10n.queueRemove,
                              icon: const Icon(Icons.close),
                              onPressed: () =>
                                  _removeTrack(ref, playlist, track),
                            ),
                            onTap: () {
                              ref
                                  .read(playbackProvider.notifier)
                                  .playAll(playlist.tracks, index: index);
                              context.push('/player');
                            },
                          );
                        },
                      ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _renamePlaylist(
    BuildContext context,
    WidgetRef ref,
    Playlist playlist,
  ) async {
    final newName = await showDialog<String>(
      context: context,
      builder: (_) =>
          PlaylistNameDialog(initialName: playlist.name, rename: true),
    );
    if (newName == null || newName.trim().isEmpty) return;
    await ref
        .read(playlistRepositoryProvider)
        .rename(playlist.id, newName.trim());
    ref.invalidate(playlistsProvider);
  }

  Future<void> _confirmDeletePlaylist(
    BuildContext context,
    WidgetRef ref,
    Playlist playlist,
  ) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        constraints: desktopDialogConstraints(dialogContext),
        title: Text(AppLocalizations.of(dialogContext).plDelete),
        content: Text(AppLocalizations.of(dialogContext).plDelete),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: Text(AppLocalizations.of(dialogContext).plCancel),
          ),
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: Text(AppLocalizations.of(dialogContext).plDeleteAction),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    await deleteImportedPlaylistCover(playlist.coverPath);
    await ref.read(playlistRepositoryProvider).remove(playlist.id);
    ref.invalidate(playlistsProvider);
    if (!context.mounted) return;
    if (context.canPop()) context.pop();
  }

  Future<void> _removeTrack(
    WidgetRef ref,
    Playlist playlist,
    SourceTrack track,
  ) async {
    await ref.read(playlistRepositoryProvider).removeTrack(playlist.id, track);
    ref.invalidate(playlistsProvider);
  }
}
