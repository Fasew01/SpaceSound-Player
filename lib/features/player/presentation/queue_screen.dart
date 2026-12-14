import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:spacesound/core/i18n/generated/app_localizations.dart';
import 'package:spacesound/features/player/playback_controller.dart';
import 'package:spacesound/shared/motion/spring_motion.dart';
import 'package:spacesound/shared/widgets/cover_art.dart';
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

    return Scaffold(
      appBar: AppBar(
        title: Text(l10n.queueTitle),
        leading: BackButton(onPressed: () => context.pop()),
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
                    contentPadding: const EdgeInsets.symmetric(horizontal: 16),
                    leading: CoverArt(
                      url: track.artworkUrl,
                      size: 44,
                      radius: 8,
                    ),
                    title: Text(
                      track.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: isCurrent
                          ? TextStyle(
                              color: Theme.of(context).colorScheme.primary,
                              fontWeight: FontWeight.w600,
                            )
                          : null,
                    ),
                    subtitle: Text(
                      track.artist,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    trailing: SpringTap(
                      scale: 0.88,
                      child: IconButton(
                        tooltip: l10n.queueRemove,
                        icon: const Icon(Icons.close),
                        onPressed: () => notifier.removeFromQueue(index),
                      ),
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
