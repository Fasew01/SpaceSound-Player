import 'dart:math' as math;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart' hide RepeatMode;
import 'package:spacesound/core/i18n/generated/app_localizations.dart';
import 'package:spacesound/features/lyrics/lyrics_panel.dart';
import 'package:spacesound/shared/widgets/cover_art.dart';
import 'package:spacesound/shared/widgets/track_context_menu.dart';
import 'package:spacesound/shared/widgets/cover_backdrop.dart';
import 'package:spacesound/features/player/playback_controller.dart';
import 'package:spacesound/features/sources/models/source_track.dart';
import 'package:spacesound/shared/motion/spring_motion.dart';
import 'package:spacesound/shared/widgets/empty_state.dart';

/// Opens the playback queue as a bottom sheet above the player.
///
/// `useRootNavigator` makes the sheet appear over the fullscreen player on
/// Android, not inside the player route.
void openQueueSheet(BuildContext context) {
  final container = ProviderScope.containerOf(context, listen: false);
  final state = container.read(playbackProvider);
  showModalBottomSheet<void>(
    context: context,
    useRootNavigator: true,
    builder: (sheetContext) => QueueBottomSheet(tracks: state.queue),
  );
}

/// Bottom sheet with the current queue tracks.
class QueueBottomSheet extends StatelessWidget {
  const QueueBottomSheet({super.key, required this.tracks});

  final List<SourceTrack> tracks;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return SafeArea(
      top: false,
      child: tracks.isEmpty
          ? ListView(
              shrinkWrap: true,
              children: [
                Padding(
                  padding: const EdgeInsets.all(16),
                  child: Text(l10n.queueEmptyTitle),
                ),
              ],
            )
          : ListView(
              shrinkWrap: true,
              children: [
                Padding(
                  padding: const EdgeInsets.all(16),
                  child: Text(
                    l10n.queueTitle,
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                ),
                for (final track in tracks)
                  ListTile(
                    leading: CoverArt(
                      url: track.artworkUrl,
                      size: 40,
                      radius: 8,
                    ),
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
                  ),
              ],
            ),
    );
  }
}

/// Full-screen player: cover, transport, progress, like and queue.
class PlayerScreen extends ConsumerStatefulWidget {
  /// Creates the player screen.
  const PlayerScreen({super.key});

  @override
  ConsumerState<PlayerScreen> createState() => _PlayerScreenState();
}

class _PlayerScreenState extends ConsumerState<PlayerScreen> {
  double? _dragSeconds;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final state = ref.watch(playbackProvider);
    final track = state.current;
    final notifier = ref.read(playbackProvider.notifier);
    final colors = Theme.of(context).colorScheme;

    if (track == null) {
      return Scaffold(
        appBar: AppBar(title: Text(l10n.playerNowPlaying)),
        body: EmptyState(
          icon: Icons.music_off,
          title: l10n.searchEmptyTitle,
          body: l10n.searchEmptyBody,
        ),
      );
    }

    final total = state.duration ?? track.duration ?? Duration.zero;
    final maxSeconds = total.inMilliseconds / 1000;
    final seconds = _dragSeconds ?? state.position.inMilliseconds / 1000;
    final wide = MediaQuery.sizeOf(context).width > 800;

    return Scaffold(
      // The wide player is full screen with no top bar, like the desktop
      // reference. Only a round collapse button floats in the corner.
      appBar: wide
          ? null
          : AppBar(
              title: Text(l10n.playerNowPlaying),
              leading: Navigator.canPop(context)
                  ? IconButton(
                      icon: const Icon(Icons.arrow_back),
                      onPressed: () => context.pop(),
                    )
                  : null,
              actions: [
                SpringTap(
                  scale: 0.86,
                  child: IconButton(
                    tooltip: l10n.playerAddToQueue,
                    icon: const Icon(Icons.playlist_add),
                    onPressed: () => notifier.enqueue(track),
                  ),
                ),
                SpringTap(
                  scale: 0.86,
                  child: IconButton(
                    tooltip: l10n.queueTitle,
                    icon: const Icon(Icons.queue_music),
                    onPressed: () => openQueueSheet(context),
                  ),
                ),
                _LikeButton(
                  liked: state.liked,
                  tooltip: state.liked ? l10n.playerUnlike : l10n.playerLike,
                  color: colors.error,
                  onPressed: notifier.toggleLike,
                ),
              ],
            ),
      body: CoverBackdrop(
        url: track.artworkUrl,
        // Wide screens keep the left column in place when the right column
        // switches to "lyrics not found".
        child: wide
            ? SafeArea(
                top: true,
                bottom: true,
                child: Stack(
                  children: [
                    Positioned.fill(
                      child: _wideLayout(
                        context,
                        track,
                        state,
                        notifier,
                        colors,
                        l10n,
                        total,
                        maxSeconds,
                        seconds,
                      ),
                    ),
                    Positioned(
                      top: 16,
                      right: 20,
                      child: _CollapseButton(
                        tooltip: l10n.playerMinimize,
                        onPressed: () {
                          if (context.canPop()) context.pop();
                        },
                      ),
                    ),
                  ],
                ),
              )
            : AnimatedSwitcher(
                duration: Motion.slow,
                switchInCurve: Motion.spring,
                switchOutCurve: Motion.settle,
                child: SafeArea(
                  top: true,
                  bottom: true,
                  key: ValueKey(track.id),
                  child: SizedBox(
                    width: double.infinity,
                    height: double.infinity,
                    child: _narrowLayout(
                      context,
                      track,
                      state,
                      notifier,
                      colors,
                      l10n,
                      total,
                      maxSeconds,
                      seconds,
                    ),
                  ),
                ),
              ),
      ),
    );
  }

  Widget _wideLayout(
    BuildContext context,
    SourceTrack track,
    PlaybackSnapshot state,
    PlaybackController notifier,
    ColorScheme colors,
    AppLocalizations l10n,
    Duration total,
    double maxSeconds,
    double seconds,
  ) {
    final theme = Theme.of(context);
    return LayoutBuilder(
      builder: (context, box) {
        // 340 px cover when the window allows it, a little less otherwise.
        final cover = math.min(340.0, box.maxWidth * 0.42 - 72);
        return Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            Expanded(
              flex: 42,
              child: Center(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 24,
                    vertical: 24,
                  ),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      _HoverCover(
                        track: track,
                        state: state,
                        notifier: notifier,
                        colors: colors,
                        l10n: l10n,
                        size: cover,
                        onLyrics: () => showDialog<void>(
                          context: context,
                          builder: (context) => const Dialog.fullscreen(
                            child: SafeArea(
                              child: Padding(
                                padding: EdgeInsets.all(16),
                                child: LyricsPanel(fullscreen: true),
                              ),
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(height: 26),
                      Text(
                        track.title,
                        style: theme.textTheme.headlineSmall?.copyWith(
                          fontWeight: FontWeight.w700,
                          color: Colors.white,
                        ),
                        maxLines: 2,
                        textAlign: TextAlign.center,
                        overflow: TextOverflow.ellipsis,
                      ),
                      const SizedBox(height: 6),
                      Text(
                        track.artist,
                        style: theme.textTheme.bodyLarge?.copyWith(
                          color: Colors.white.withValues(alpha: 0.62),
                        ),
                        maxLines: 1,
                        textAlign: TextAlign.center,
                        overflow: TextOverflow.ellipsis,
                      ),
                      const SizedBox(height: 20),
                      SizedBox(
                        width: cover,
                        child: SliderTheme(
                          data: SliderTheme.of(context).copyWith(
                            trackHeight: 3,
                            activeTrackColor: Colors.white,
                            inactiveTrackColor: Colors.white.withValues(
                              alpha: 0.22,
                            ),
                            thumbColor: Colors.white,
                            overlayColor: Colors.white.withValues(alpha: 0.12),
                            thumbShape: const RoundSliderThumbShape(
                              enabledThumbRadius: 6,
                            ),
                            overlayShape: const RoundSliderOverlayShape(
                              overlayRadius: 14,
                            ),
                          ),
                          child: Slider(
                            value: seconds.clamp(
                              0,
                              maxSeconds == 0 ? 1 : maxSeconds,
                            ),
                            max: maxSeconds == 0 ? 1 : maxSeconds,
                            onChanged: maxSeconds == 0
                                ? null
                                : (value) =>
                                      setState(() => _dragSeconds = value),
                            onChangeEnd: (value) {
                              setState(() => _dragSeconds = null);
                              notifier.seek(
                                Duration(milliseconds: (value * 1000).round()),
                              );
                            },
                          ),
                        ),
                      ),
                      if (state.error != null)
                        Padding(
                          padding: const EdgeInsets.only(top: 12),
                          child: Text(
                            l10n.playerError,
                            style: TextStyle(color: colors.error),
                            textAlign: TextAlign.center,
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ),
            Expanded(
              flex: 58,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(8, 24, 32, 24),
                child: LyricsPanel(track: track, embedded: true),
              ),
            ),
          ],
        );
      },
    );
  }

  Widget _narrowLayout(
    BuildContext context,
    SourceTrack track,
    PlaybackSnapshot state,
    PlaybackController notifier,
    ColorScheme colors,
    AppLocalizations l10n,
    Duration total,
    double maxSeconds,
    double seconds,
  ) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 16),
      child: Column(
        children: [
          Expanded(
            flex: 3,
            child: LayoutBuilder(
              builder: (context, box) {
                final side = math.min(box.maxWidth, box.maxHeight) * 0.95;
                return Center(
                  child: CoverArt(
                    url: track.artworkUrl,
                    size: side,
                    radius: 24,
                    memCacheWidth: 500,
                    memCacheHeight: 500,
                  ),
                );
              },
            ),
          ),
          const SizedBox(height: 16),
          Row(
            children: [
              Expanded(
                child: Text(
                  track.title,
                  style: Theme.of(context).textTheme.headlineSmall,
                  maxLines: 2,
                  textAlign: TextAlign.center,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              TrackContextMenu(
                track: track,
                onAddToQueue: () => notifier.enqueue(track),
                onAddToPlaylist: () => addTrackToPlaylist(context, track),
              ),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            track.artist,
            style: Theme.of(context).textTheme.bodyLarge
                ?.copyWith(color: colors.onSurfaceVariant),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
          const SizedBox(height: 16),
          Slider(
            value: seconds.clamp(0, maxSeconds == 0 ? 1 : maxSeconds),
            max: maxSeconds == 0 ? 1 : maxSeconds,
            onChanged: maxSeconds == 0
                ? null
                : (value) => setState(() => _dragSeconds = value),
            onChangeEnd: (value) {
              setState(() => _dragSeconds = null);
              notifier.seek(Duration(milliseconds: (value * 1000).round()));
            },
          ),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [Text(_format(state.position)), Text(_format(total))],
          ),
          if (state.error != null)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text(
                l10n.playerError,
                style: TextStyle(color: colors.error),
                textAlign: TextAlign.center,
              ),
            ),
          const SizedBox(height: 8),
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              SpringTap(
                scale: 0.86,
                child: IconButton(
                  tooltip: l10n.playerPrevious,
                  iconSize: 36,
                  icon: const Icon(Icons.skip_previous),
                  onPressed: notifier.previous,
                ),
              ),
              const SizedBox(width: 16),
              SpringTap(
                scale: 0.86,
                child: IconButton.filled(
                  tooltip: state.playing ? l10n.playerPause : l10n.playerPlay,
                  iconSize: 44,
                  icon: _PlayIcon(playing: state.playing, size: 44),
                  onPressed: notifier.togglePlay,
                ),
              ),
              const SizedBox(width: 16),
              SpringTap(
                scale: 0.86,
                child: IconButton(
                  tooltip: l10n.playerNext,
                  iconSize: 36,
                  icon: const Icon(Icons.skip_next),
                  onPressed: notifier.next,
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              IconButton(
                tooltip: 'Repeat',
                icon: Icon(
                  state.repeat == RepeatMode.one
                      ? Icons.repeat_one
                      : Icons.repeat,
                  color: state.repeat == RepeatMode.off
                      ? null
                      : Theme.of(context).colorScheme.primary,
                ),
                onPressed: () {
                  final next = switch (state.repeat) {
                    RepeatMode.off => RepeatMode.all,
                    RepeatMode.all => RepeatMode.one,
                    RepeatMode.one => RepeatMode.off,
                  };
                  notifier.setRepeat(next);
                },
              ),
              IconButton(
                tooltip: 'Shuffle',
                icon: Icon(
                  Icons.shuffle,
                  color: state.shuffle
                      ? Theme.of(context).colorScheme.primary
                      : null,
                ),
                onPressed: notifier.toggleShuffle,
              ),
              PopupMenuButton<SleepTimer>(
                tooltip: 'Sleep timer',
                icon: Icon(
                  Icons.bedtime,
                  color: state.sleepTimer == SleepTimer.off
                      ? null
                      : Theme.of(context).colorScheme.primary,
                ),
                onSelected: notifier.setSleepTimer,
                itemBuilder: (context) => const [
                  PopupMenuItem(value: SleepTimer.off, child: Text('Off')),
                  PopupMenuItem(value: SleepTimer.m15, child: Text('15 min')),
                  PopupMenuItem(value: SleepTimer.m30, child: Text('30 min')),
                  PopupMenuItem(value: SleepTimer.m45, child: Text('45 min')),
                  PopupMenuItem(value: SleepTimer.m60, child: Text('60 min')),
                  PopupMenuItem(
                    value: SleepTimer.endOfTrack,
                    child: Text('End of track'),
                  ),
                ],
              ),
            ],
          ),
          const SizedBox(height: 12),
          Expanded(flex: 4, child: LyricsPanel(track: track)),
        ],
      ),
    );
  }

  static String _format(Duration value) {
    final minutes = value.inMinutes.remainder(60).toString().padLeft(2, '0');
    final seconds = value.inSeconds.remainder(60).toString().padLeft(2, '0');
    return value.inHours > 0
        ? '${value.inHours}:$minutes:$seconds'
        : '$minutes:$seconds';
  }
}

/// Round, semi-transparent collapse button for the full-screen player.
class _CollapseButton extends StatelessWidget {
  const _CollapseButton({required this.tooltip, required this.onPressed});

  final String tooltip;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.white.withValues(alpha: 0.12),
      shape: const CircleBorder(),
      clipBehavior: Clip.antiAlias,
      child: IconButton(
        tooltip: tooltip,
        icon: const Icon(
          Icons.keyboard_arrow_down_rounded,
          color: Colors.white,
        ),
        onPressed: onPressed,
      ),
    );
  }
}

/// Large cover with controls that appear only while the mouse is over it.
class _HoverCover extends StatefulWidget {
  const _HoverCover({
    required this.track,
    required this.state,
    required this.notifier,
    required this.colors,
    required this.l10n,
    required this.size,
    required this.onLyrics,
  });

  final SourceTrack track;
  final PlaybackSnapshot state;
  final PlaybackController notifier;
  final ColorScheme colors;
  final AppLocalizations l10n;
  final double size;
  final VoidCallback onLyrics;

  @override
  State<_HoverCover> createState() => _HoverCoverState();
}

class _HoverCoverState extends State<_HoverCover> {
  bool _hovering = false;

  @override
  Widget build(BuildContext context) {
    final state = widget.state;
    final notifier = widget.notifier;
    final colors = widget.colors;
    final l10n = widget.l10n;
    final radius = BorderRadius.circular(16);
    return MouseRegion(
      onEnter: (_) => setState(() => _hovering = true),
      onExit: (_) => setState(() => _hovering = false),
      child: SizedBox(
        width: widget.size,
        height: widget.size,
        child: Stack(
          fit: StackFit.expand,
          children: [
            DecoratedBox(
              decoration: BoxDecoration(
                borderRadius: radius,
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: 0.45),
                    blurRadius: 48,
                    offset: const Offset(0, 20),
                  ),
                ],
              ),
              child: ClipRRect(
                borderRadius: radius,
                child: CoverArt(
                  url: widget.track.artworkUrl,
                  size: widget.size,
                  radius: 0,
                  memCacheWidth: 500,
                  memCacheHeight: 500,
                ),
              ),
            ),
            AnimatedOpacity(
              opacity: _hovering ? 1 : 0,
              duration: const Duration(milliseconds: 220),
              curve: Curves.easeOut,
              child: IgnorePointer(
                ignoring: !_hovering,
                child: Container(
                  decoration: BoxDecoration(
                    color: Colors.black.withValues(alpha: 0.55),
                    borderRadius: radius,
                  ),
                  padding: const EdgeInsets.all(12),
                  child: Stack(
                    children: [
                      Align(
                        alignment: Alignment.topLeft,
                        child: _CoverAction(
                          icon: Icons.subject_rounded,
                          tooltip: l10n.lyricsTitle,
                          onPressed: widget.onLyrics,
                        ),
                      ),
                      Align(
                        alignment: Alignment.topRight,
                        child: _CoverAction(
                          icon: Icons.queue_music_rounded,
                          tooltip: l10n.queueTitle,
                          onPressed: () => openQueueSheet(context),
                        ),
                      ),
                      Align(
                        alignment: Alignment.bottomRight,
                        child: _CoverAction(
                          icon: state.liked
                              ? Icons.favorite_rounded
                              : Icons.favorite_border_rounded,
                          color: state.liked ? colors.error : Colors.white,
                          tooltip: state.liked
                              ? l10n.playerUnlike
                              : l10n.playerLike,
                          onPressed: notifier.toggleLike,
                        ),
                      ),
                      Align(
                        alignment: Alignment.center,
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            _CoverAction(
                              icon: Icons.shuffle_rounded,
                              tooltip: 'Shuffle',
                              color: state.shuffle ? colors.primary : null,
                              onPressed: notifier.toggleShuffle,
                            ),
                            _CoverAction(
                              icon: Icons.skip_previous_rounded,
                              tooltip: l10n.playerPrevious,
                              onPressed: notifier.previous,
                            ),
                            const SizedBox(width: 10),
                            IconButton.filled(
                              tooltip: state.playing
                                  ? l10n.playerPause
                                  : l10n.playerPlay,
                              iconSize: 34,
                              padding: const EdgeInsets.all(15),
                              icon: Icon(
                                state.playing
                                    ? Icons.pause_rounded
                                    : Icons.play_arrow_rounded,
                              ),
                              onPressed: notifier.togglePlay,
                            ),
                            const SizedBox(width: 10),
                            _CoverAction(
                              icon: Icons.skip_next_rounded,
                              tooltip: l10n.playerNext,
                              onPressed: notifier.next,
                            ),
                            _CoverAction(
                              icon: state.repeat == RepeatMode.one
                                  ? Icons.repeat_one_rounded
                                  : Icons.repeat_rounded,
                              tooltip: 'Repeat',
                              color: state.repeat == RepeatMode.off
                                  ? null
                                  : colors.primary,
                              onPressed: () {
                                final next = switch (state.repeat) {
                                  RepeatMode.off => RepeatMode.all,
                                  RepeatMode.all => RepeatMode.one,
                                  RepeatMode.one => RepeatMode.off,
                                };
                                notifier.setRepeat(next);
                              },
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Small round button used on top of the cover overlay.
class _CoverAction extends StatelessWidget {
  const _CoverAction({
    required this.icon,
    required this.tooltip,
    required this.onPressed,
    this.color,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback onPressed;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    return IconButton(
      tooltip: tooltip,
      iconSize: 22,
      padding: EdgeInsets.zero,
      constraints: const BoxConstraints.tightFor(width: 40, height: 40),
      style: IconButton.styleFrom(
        backgroundColor: Colors.white.withValues(alpha: 0.14),
        foregroundColor: color ?? Colors.white,
      ),
      icon: Icon(icon),
      onPressed: onPressed,
    );
  }
}

/// Play/pause glyph with a spring swap when the state changes.
class _PlayIcon extends StatelessWidget {
  const _PlayIcon({required this.playing, this.size});

  final bool playing;
  final double? size;

  @override
  Widget build(BuildContext context) {
    return AnimatedSwitcher(
      duration: Motion.quick,
      switchInCurve: Motion.spring,
      switchOutCurve: Motion.settle,
      transitionBuilder: (child, animation) =>
          ScaleTransition(scale: animation, child: child),
      child: Icon(
        playing ? Icons.pause : Icons.play_arrow,
        key: ValueKey(playing),
        size: size,
      ),
    );
  }
}

/// Heart button: spring press plus a small pop on state change.
class _LikeButton extends StatelessWidget {
  const _LikeButton({
    required this.liked,
    required this.tooltip,
    required this.color,
    required this.onPressed,
  });

  final bool liked;
  final String tooltip;
  final Color color;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    return SpringTap(
      scale: 0.86,
      child: IconButton(
        tooltip: tooltip,
        icon: AnimatedSwitcher(
          duration: Motion.quick,
          switchInCurve: Motion.spring,
          switchOutCurve: Motion.settle,
          transitionBuilder: (child, animation) =>
              ScaleTransition(scale: animation, child: child),
          child: Icon(
            liked ? Icons.favorite : Icons.favorite_border,
            key: ValueKey(liked),
            color: liked ? color : null,
          ),
        ),
        onPressed: onPressed,
      ),
    );
  }
}
