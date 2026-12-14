import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:spacesound/core/i18n/generated/app_localizations.dart';
import 'package:spacesound/shared/motion/spring_motion.dart';
import 'package:spacesound/shared/widgets/cover_art.dart';
import 'package:spacesound/features/player/playback_controller.dart';

/// Compact player above the navigation bar (spec 8.2). Hidden without a track.
class MiniPlayer extends ConsumerWidget {
  /// Creates the mini player.
  const MiniPlayer({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(playbackProvider);
    final track = state.current;
    if (track == null) return const SizedBox.shrink();

    final l10n = AppLocalizations.of(context);
    final colors = Theme.of(context).colorScheme;
    return Material(
      color: colors.surfaceContainerHigh,
      child: InkWell(
        onTap: () => context.push('/player'),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            LinearProgressIndicator(value: state.progress, minHeight: 2),
            ListTile(
              dense: true,
              leading: CoverArt(url: track.artworkUrl, size: 40, radius: 8),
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
              trailing: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  SpringTap(
                    scale: 0.86,
                    child: IconButton(
                      tooltip: l10n.playerPrevious,
                      icon: const Icon(Icons.skip_previous),
                      onPressed: ref.read(playbackProvider.notifier).previous,
                    ),
                  ),
                  SpringTap(
                    scale: 0.86,
                    child: IconButton(
                      tooltip: state.playing
                          ? l10n.playerPause
                          : l10n.playerPlay,
                      icon: Icon(
                        state.playing ? Icons.pause : Icons.play_arrow,
                      ),
                      onPressed: ref.read(playbackProvider.notifier).togglePlay,
                    ),
                  ),
                  SpringTap(
                    scale: 0.86,
                    child: IconButton(
                      tooltip: l10n.playerNext,
                      icon: const Icon(Icons.skip_next),
                      onPressed: ref.read(playbackProvider.notifier).next,
                    ),
                  ),
                  SpringTap(
                    scale: 0.86,
                    child: IconButton(
                      tooltip: state.liked
                          ? l10n.playerUnlike
                          : l10n.playerLike,
                      icon: Icon(
                        state.liked ? Icons.favorite : Icons.favorite_border,
                        color: state.liked ? colors.error : null,
                      ),
                      onPressed: ref.read(playbackProvider.notifier).toggleLike,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
