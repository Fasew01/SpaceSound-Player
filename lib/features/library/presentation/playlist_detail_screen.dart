import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:spacesound/core/i18n/generated/app_localizations.dart';
import 'package:spacesound/core/db/library_repository.dart';
import 'package:spacesound/core/providers/db_providers.dart';
import 'package:spacesound/features/player/playback_controller.dart';
import 'package:spacesound/features/sources/models/source_track.dart';
import 'package:spacesound/shared/widgets/cover_art.dart';

/// Detail screen for a user playlist: tracks in queue format, play all,
/// rename, delete and remove track actions.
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
    return Scaffold(
      appBar: AppBar(
        title: Text(playlist.name),
        actions: [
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
            onPressed: () {
              ref.read(playbackProvider.notifier).playAll(playlist.tracks);
              context.push('/player');
            },
            child: Text(l10n.plListenAll),
          ),
        ],
      ),
      body: playlist.tracks.isEmpty
          ? Center(child: Text(l10n.plEmpty))
          : ListView.builder(
              itemCount: playlist.tracks.length,
              itemBuilder: (context, index) {
                final track = playlist.tracks[index];
                return ListTile(
                  leading: CoverArt(url: track.artworkUrl, size: 44, radius: 8),
                  title: Text(
                    track.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  subtitle: Text(
                    track.artist,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  trailing: IconButton(
                    tooltip: l10n.queueRemove,
                    icon: const Icon(Icons.close),
                    onPressed: () => _removeTrack(ref, playlist, track),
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
    );
  }

  Future<void> _renamePlaylist(
    BuildContext context,
    WidgetRef ref,
    Playlist playlist,
  ) async {
    final controller = TextEditingController(text: playlist.name);
    final newName = await showDialog<String>(
      context: context,
      builder: (dialogContext) {
        final l10n = AppLocalizations.of(dialogContext);
        return AlertDialog(
          title: Text(l10n.plRename),
          content: TextField(
            controller: controller,
            decoration: InputDecoration(hintText: l10n.plNameHint),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(controller.text),
              child: Text(l10n.plCreateAction),
            ),
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(null),
              child: Text(l10n.plCancel),
            ),
          ],
        );
      },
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
