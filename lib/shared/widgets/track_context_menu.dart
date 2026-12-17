import 'package:material_ui/material_ui.dart';
import 'package:spacesound/core/i18n/generated/app_localizations.dart';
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

/// Adds [track] to a playlist: opens the shared picker with checkbox toggles
/// and playlist creation.
Future<void> addTrackToPlaylist(BuildContext context, SourceTrack track) =>
    showPlaylistPicker(context, track);
