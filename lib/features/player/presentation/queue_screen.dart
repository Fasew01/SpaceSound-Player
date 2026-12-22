import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:spacesound/core/i18n/generated/app_localizations.dart';
import 'package:spacesound/features/player/playback_controller.dart';
import 'package:spacesound/shared/motion/spring_motion.dart';
import 'package:spacesound/shared/widgets/artist_link.dart';
import 'package:spacesound/shared/widgets/cover_art.dart';
import 'package:spacesound/shared/widgets/track_context_menu.dart';
import 'package:spacesound/shared/widgets/empty_state.dart';

/// Playback queue: reorder is not supported yet, but tracks can be removed.
class QueueScreen extends ConsumerWidget {
  /// Creates the queue screen.
  const QueueScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final state = ref.watch(playbackProvider);
    final notifier = ref.read(playbackProvider.notifier);
    final wide = MediaQuery.sizeOf(context).width > 800;

    return Scaffold(
      appBar: AppBar(
        title: Text(l10n.queueTitle),
        leading: IconButton(
          icon: const Icon(Icons.arrow_back),
          onPressed: () => context.pop(),
        ),
        actions: [
          if (state.queue.length > state.index + 1)
            IconButton(
              tooltip: l10n.queueClear,
              icon: const Icon(Icons.playlist_remove),
              onPressed: () => notifier.clearUpcoming(),
            ),
        ],
      ),
      body: state.queue.isEmpty
          ? EmptyState(
              icon: Icons.queue_music,
              title: l10n.queueEmptyTitle,
              body: l10n.queueEmptyBody,
            )
          : ListView.builder(
              itemCount: state.queue.length,
              itemBuilder: (context, index) {
                final track = state.queue[index];
                final isCurrent = index == state.index;
                return SpringTap(
                  child: ListTile(
                    contentPadding: EdgeInsets.symmetric(
                      horizontal: wide ? 20 : 16,
                      vertical: wide ? 6 : 0,
                    ),
                    leading: CoverArt(
                      url: track.artworkUrl,
                      artist: track.artist,
                      title: track.title,
                      size: wide ? 56 : 44,
                      radius: 8,
                    ),
                    title: Text(
                      track.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style:
                          (isCurrent
                              ? TextStyle(
                                  color: Theme.of(context).colorScheme.primary,
                                  fontWeight: FontWeight.w600,
                                )
                              : null) ??
                          (wide
                              ? Theme.of(context).textTheme.titleMedium
                              : null),
                    ),
                    subtitle: ArtistLink(artist: track.artist, maxLines: 1),
                    trailing: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        SpringTap(
                          scale: 0.88,
                          child: IconButton(
                            tooltip: l10n.queueRemove,
                            icon: const Icon(Icons.close),
                            onPressed: () => notifier.removeFromQueue(index),
                          ),
                        ),
                        TrackContextMenu(
                          track: track,
                          onAddToQueue: () => notifier.enqueue(track),
                          onAddToPlaylist: () =>
                              addTrackToPlaylist(context, track),
                        ),
                      ],
                    ),
                    onTap: () {
                      notifier.playAt(index);
                      context.push('/player');
                    },
                  ),
                );
              },
            ),
    );
  }
}
