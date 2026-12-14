import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:spacesound/core/i18n/generated/app_localizations.dart';
import 'package:spacesound/shared/motion/spring_motion.dart';
import 'package:spacesound/shared/widgets/cover_art.dart';
import 'package:spacesound/features/player/playback_controller.dart';

/// Compact player above the navigation bar (spec 8.2).
///
/// It keeps the last track while it fades out, so the layout never jumps.
class MiniPlayer extends ConsumerStatefulWidget {
  /// Creates the mini player.
  const MiniPlayer({super.key});

  @override
  ConsumerState<MiniPlayer> createState() => _MiniPlayerState();
}

class _MiniPlayerState extends ConsumerState<MiniPlayer> {
  PlaybackSnapshot? _last;

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(playbackProvider);
    if (state.current != null) _last = state;
    final snapshot = state.current != null ? state : _last;
    final track = snapshot?.current;
    if (snapshot == null || track == null) return const SizedBox.shrink();

    final l10n = AppLocalizations.of(context);
    final colors = Theme.of(context).colorScheme;
    final wide = MediaQuery.sizeOf(context).width >= 600;
    final barHeight = wide ? 76.0 : 68.0;
    final notifier = ref.read(playbackProvider.notifier);

    return Material(
      color: colors.surfaceContainerHigh,
      child: InkWell(
        onTap: () => context.push('/player'),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            LinearProgressIndicator(
              value: snapshot.progress,
              minHeight: 3,
              backgroundColor: colors.surfaceContainerHighest,
            ),
            SizedBox(
              height: barHeight,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 12),
                child: Row(
                  children: [
                    CoverArt(url: track.artworkUrl, size: 52, radius: 10),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            track.title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: Theme.of(context).textTheme.bodyLarge
                                ?.copyWith(
                                  fontWeight: FontWeight.w600,
                                  fontSize: wide ? 16 : 15,
                                ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            track.artist,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: Theme.of(context).textTheme.bodySmall
                                ?.copyWith(color: colors.onSurfaceVariant),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 4),
                    SpringTap(
                      scale: 0.86,
                      child: IconButton(
                        tooltip: l10n.playerPrevious,
                        iconSize: 26,
                        visualDensity: VisualDensity.compact,
                        icon: const Icon(Icons.skip_previous_rounded),
                        onPressed: notifier.previous,
                      ),
                    ),
                    SpringTap(
                      scale: 0.86,
                      child: IconButton.filledTonal(
                        tooltip: snapshot.playing
                            ? l10n.playerPause
                            : l10n.playerPlay,
                        iconSize: 26,
                        visualDensity: VisualDensity.compact,
                        icon: Icon(
                          snapshot.playing
                              ? Icons.pause_rounded
                              : Icons.play_arrow_rounded,
                        ),
                        onPressed: notifier.togglePlay,
                      ),
                    ),
                    SpringTap(
                      scale: 0.86,
                      child: IconButton(
                        tooltip: l10n.playerNext,
                        iconSize: 26,
                        visualDensity: VisualDensity.compact,
                        icon: const Icon(Icons.skip_next_rounded),
                        onPressed: notifier.next,
                      ),
                    ),
                    SpringTap(
                      scale: 0.86,
                      child: IconButton(
                        tooltip: snapshot.liked
                            ? l10n.playerUnlike
                            : l10n.playerLike,
                        iconSize: 26,
                        visualDensity: VisualDensity.compact,
                        icon: Icon(
                          snapshot.liked
                              ? Icons.favorite_rounded
                              : Icons.favorite_border_rounded,
                          color: snapshot.liked ? colors.error : null,
                        ),
                        onPressed: notifier.toggleLike,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
