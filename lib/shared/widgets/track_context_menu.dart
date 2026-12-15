import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:spacesound/core/i18n/generated/app_localizations.dart';
import 'package:spacesound/core/providers/db_providers.dart';
import 'package:spacesound/features/library/presentation/playlist_dialogs.dart';
import 'package:spacesound/features/sources/models/source_track.dart';

/// Context menu (⋮) for a track card: add to queue or add to a playlist.
class TrackContextMenu extends StatelessWidget {
  /// Creates the menu for [track].
  const TrackContextMenu({
    super.key,
    required this.track,
    this.onAddToQueue,
    this.onAddToPlaylist,
  });

  /// Track the menu belongs to.
  final SourceTrack track;

  /// Called when the user picks "Add to queue".
  final VoidCallback? onAddToQueue;

  /// Called when the user picks "Add to playlist".
  final VoidCallback? onAddToPlaylist;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return PopupMenuButton<String>(
      tooltip: '⋮',
      icon: const Icon(Icons.more_vert),
      onSelected: (value) {
        switch (value) {
          case 'queue':
            onAddToQueue?.call();
          case 'playlist':
            onAddToPlaylist?.call();
        }
      },
      itemBuilder: (context) => [
        PopupMenuItem(value: 'queue', child: Text(l10n.playerAddToQueue)),
        PopupMenuItem(value: 'playlist', child: Text(l10n.plAddTo)),
      ],
    );
  }
}

/// Adds [track] to a playlist: a dialog with the existing playlists or a new
/// playlist dialog when none exist.
Future<void> addTrackToPlaylist(BuildContext context, SourceTrack track) async {
  final container = ProviderScope.containerOf(context, listen: false);
  final repository = container.read(playlistRepositoryProvider);
  final playlists = await repository.all();
  if (playlists.isEmpty) {
    if (!context.mounted) return;
    final name = await promptPlaylistName(context);
    if (name == null || name.trim().isEmpty) return;
    final id = await repository.create(name.trim());
    await repository.addTrack(id, track);
    container.invalidate(playlistsProvider);
    return;
  }
  if (!context.mounted) return;
  final choice = await showDialog<int>(
    context: context,
    builder: (dialogContext) {
      final l10n = AppLocalizations.of(dialogContext);
      return AlertDialog(
        title: Text(l10n.plNewTitle),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final playlist in playlists)
              ListTile(
                title: Text(playlist.name),
                onTap: () => Navigator.of(dialogContext).pop(playlist.id),
              ),
            ListTile(
              title: Text('+ ${l10n.plCreate}'),
              onTap: () => Navigator.of(dialogContext).pop(-1),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(null),
            child: Text(l10n.plCancel),
          ),
        ],
      );
    },
  );
  if (choice == null || choice < 0) return;
  final playlist = playlists.firstWhere((p) => p.id == choice);
  await repository.addTrack(playlist.id, track);
  container.invalidate(playlistsProvider);
}
