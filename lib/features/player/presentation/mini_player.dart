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
                    _VolumeControl(
                      volume: snapshot.volume,
                      onVolumeChanged: notifier.setVolume,
                      onMuteToggle: notifier.toggleMute,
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

/// Desktop volume control for the mini player.
///
/// Shows a vertical slider popup while the mouse hovers the speaker icon
/// or the slider itself.
class _VolumeControl extends StatefulWidget {
  const _VolumeControl({
    required this.volume,
    required this.onVolumeChanged,
    required this.onMuteToggle,
  });

  final double volume;
  final Future<void> Function(double) onVolumeChanged;
  final Future<void> Function() onMuteToggle;

  @override
  State<_VolumeControl> createState() => _VolumeControlState();
}

class _VolumeControlState extends State<_VolumeControl> {
  final LayerLink _link = LayerLink();
  OverlayEntry? _entry;
  bool _hoveringIcon = false;
  bool _hoveringPopup = false;

  IconData get _icon {
    if (widget.volume <= 0) return Icons.volume_off;
    if (widget.volume < 0.5) return Icons.volume_down;
    return Icons.volume_up;
  }

  @override
  void didUpdateWidget(covariant _VolumeControl oldWidget) {
    super.didUpdateWidget(oldWidget);
    _entry?.markNeedsBuild();
  }

  void _showPopup() {
    if (_entry != null) return;
    _entry = OverlayEntry(
      builder: (context) {
        return Consumer(
          builder: (context, ref, _) {
            final snapshot = ref.watch(playbackProvider);
            final volume = snapshot.volume;
            final theme = Theme.of(context);
            final colors = theme.colorScheme;
            return Positioned(
              width: 48,
              height: 164,
              child: CompositedTransformFollower(
                link: _link,
                showWhenUnlinked: false,
                targetAnchor: Alignment.topCenter,
                followerAnchor: Alignment.bottomCenter,
                offset: const Offset(0, -10),
                child: MouseRegion(
                  onEnter: (_) {
                    _hoveringPopup = true;
                  },
                  onExit: (_) {
                    _hoveringPopup = false;
                    _scheduleHide();
                  },
                  child: Material(
                    color: Colors.transparent,
                    child: SizedBox(
                      width: 48,
                      height: 164,
                      child: Container(
                        decoration: BoxDecoration(
                          color: const Color(0xFF1A1D26),
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(
                            color: colors.outlineVariant,
                            width: 1,
                          ),
                        ),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 10,
                        ),
                        child: StatefulBuilder(
                          builder: (context, setOverlayState) {
                            return Column(
                              children: [
                                SizedBox(
                                  height: 22,
                                  child: Align(
                                    alignment: Alignment.center,
                                    child: Text(
                                      '${(volume * 100).round()}%',
                                      style: theme.textTheme.labelSmall
                                          ?.copyWith(color: colors.onSurface),
                                    ),
                                  ),
                                ),
                                const SizedBox(height: 8),
                                Expanded(
                                  child: RotatedBox(
                                    quarterTurns: 3,
                                    child: SliderTheme(
                                      data: SliderTheme.of(context).copyWith(
                                        trackHeight: 4,
                                        activeTrackColor: colors.primary,
                                        inactiveTrackColor:
                                            colors.surfaceContainerHighest,
                                        thumbColor: colors.primary,
                                        overlayColor: Colors.transparent,
                                      ),
                                      child: Slider(
                                        min: 0,
                                        max: 1,
                                        value: volume.clamp(0, 1),
                                        onChanged: (value) {
                                          ref
                                              .read(playbackProvider.notifier)
                                              .setVolume(value);
                                          setOverlayState(() {});
                                        },
                                      ),
                                    ),
                                  ),
                                ),
                              ],
                            );
                          },
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            );
          },
        );
      },
    );
    Overlay.of(context).insert(_entry!);
  }

  void _scheduleHide() {
    Future<void>.delayed(const Duration(milliseconds: 150), () {
      if (!mounted) return;
      if (_hoveringIcon || _hoveringPopup) return;
      _entry?.remove();
      _entry = null;
    });
  }

  @override
  void dispose() {
    _entry?.remove();
    _entry = null;
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return MouseRegion(
      onEnter: (_) {
        _hoveringIcon = true;
        _showPopup();
      },
      onExit: (_) {
        _hoveringIcon = false;
        _scheduleHide();
      },
      child: CompositedTransformTarget(
        link: _link,
        child: IconButton(
          icon: Icon(_icon),
          tooltip: 'Volume',
          onPressed: widget.onMuteToggle,
        ),
      ),
    );
  }
}
