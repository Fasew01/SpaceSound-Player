import 'dart:math' as math;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart' hide RepeatMode;
import 'package:spacesound/core/i18n/generated/app_localizations.dart';
import 'package:spacesound/features/lyrics/lyrics_panel.dart';
import 'package:spacesound/shared/widgets/cover_art.dart';
import 'package:spacesound/shared/widgets/cover_backdrop.dart';
import 'package:spacesound/features/player/playback_controller.dart';
import 'package:spacesound/features/sources/models/source_track.dart';
import 'package:spacesound/shared/motion/spring_motion.dart';
import 'package:spacesound/shared/widgets/empty_state.dart';

/// Full-screen player: cover, transport, progress, like and queue.
class PlayerScreen extends ConsumerStatefulWidget {
  /// Creates the player screen.
  const PlayerScreen({super.key});

  @override
  ConsumerState<PlayerScreen> createState() => _PlayerScreenState();
}

class _PlayerScreenState extends ConsumerState<PlayerScreen> {
  double? _dragSeconds;
  bool _hovering = false;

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
      appBar: AppBar(
        title: Text(l10n.playerNowPlaying),
        actions: wide
            ? null
            : [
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
                    onPressed: () => context.push('/queue'),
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
        child: AnimatedSwitcher(
          duration: Motion.slow,
          switchInCurve: Motion.spring,
          switchOutCurve: Motion.settle,
          child: SafeArea(
            key: ValueKey(track.id),
            child: wide
                ? _wideLayout(
                    context,
                    track,
                    state,
                    notifier,
                    colors,
                    l10n,
                    total,
                    maxSeconds,
                    seconds,
                  )
                : _narrowLayout(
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
    return Padding(
      padding: const EdgeInsets.all(24),
      child: Row(
        children: [
          Expanded(
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                MouseRegion(
                  onEnter: (_) => setState(() => _hovering = true),
                  onExit: (_) => setState(() => _hovering = false),
                  child: Stack(
                    alignment: Alignment.center,
                    children: [
                      CoverArt(url: track.artworkUrl, size: 320, radius: 24),
                      AnimatedOpacity(
                        opacity: _hovering ? 1.0 : 0.0,
                        duration: Motion.quick,
                        curve: Motion.settle,
                        child: Container(
                          width: 320,
                          height: 320,
                          decoration: BoxDecoration(
                            color: Colors.black.withValues(alpha: 0.55),
                            borderRadius: BorderRadius.circular(24),
                          ),
                          child: Column(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              Row(
                                mainAxisAlignment: MainAxisAlignment.center,
                                children: [
                                  SpringTap(
                                    scale: 0.86,
                                    child: IconButton(
                                      iconSize: 36,
                                      icon: const Icon(Icons.skip_previous),
                                      onPressed: notifier.previous,
                                    ),
                                  ),
                                  const SizedBox(width: 16),
                                  SpringTap(
                                    scale: 0.86,
                                    child: IconButton.filled(
                                      iconSize: 48,
                                      icon: _PlayIcon(
                                        playing: state.playing,
                                        size: 48,
                                      ),
                                      onPressed: notifier.togglePlay,
                                    ),
                                  ),
                                  const SizedBox(width: 16),
                                  SpringTap(
                                    scale: 0.86,
                                    child: IconButton(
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
                                    icon: Icon(
                                      state.repeat == RepeatMode.one
                                          ? Icons.repeat_one
                                          : Icons.repeat,
                                      color: state.repeat == RepeatMode.off
                                          ? null
                                          : colors.primary,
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
                                    icon: Icon(
                                      Icons.shuffle,
                                      color: state.shuffle
                                          ? colors.primary
                                          : null,
                                    ),
                                    onPressed: notifier.toggleShuffle,
                                  ),
                                  _LikeButton(
                                    liked: state.liked,
                                    tooltip: state.liked
                                        ? l10n.playerUnlike
                                        : l10n.playerLike,
                                    color: colors.error,
                                    onPressed: notifier.toggleLike,
                                  ),
                                  IconButton(
                                    icon: const Icon(Icons.queue_music),
                                    onPressed: () => context.push('/queue'),
                                  ),
                                  PopupMenuButton<SleepTimer>(
                                    icon: Icon(
                                      Icons.bedtime,
                                      color: state.sleepTimer == SleepTimer.off
                                          ? null
                                          : colors.primary,
                                    ),
                                    onSelected: notifier.setSleepTimer,
                                    itemBuilder: (context) => const [
                                      PopupMenuItem(
                                        value: SleepTimer.off,
                                        child: Text('Off'),
                                      ),
                                      PopupMenuItem(
                                        value: SleepTimer.m15,
                                        child: Text('15 min'),
                                      ),
                                      PopupMenuItem(
                                        value: SleepTimer.m30,
                                        child: Text('30 min'),
                                      ),
                                      PopupMenuItem(
                                        value: SleepTimer.m45,
                                        child: Text('45 min'),
                                      ),
                                      PopupMenuItem(
                                        value: SleepTimer.m60,
                                        child: Text('60 min'),
                                      ),
                                      PopupMenuItem(
                                        value: SleepTimer.endOfTrack,
                                        child: Text('End of track'),
                                      ),
                                    ],
                                  ),
                                ],
                              ),
                            ],
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 16),
                Text(
                  track.title,
                  style: Theme.of(context).textTheme.headlineSmall,
                  maxLines: 2,
                  textAlign: TextAlign.center,
                  overflow: TextOverflow.ellipsis,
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
                    notifier.seek(
                      Duration(milliseconds: (value * 1000).round()),
                    );
                  },
                ),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(_format(state.position)),
                    Text(_format(total)),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(width: 24),
          Expanded(child: LyricsPanel(track: track, embedded: true)),
        ],
      ),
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
                  ),
                );
              },
            ),
          ),
          const SizedBox(height: 16),
          Text(
            track.title,
            style: Theme.of(context).textTheme.headlineSmall,
            maxLines: 2,
            textAlign: TextAlign.center,
            overflow: TextOverflow.ellipsis,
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
