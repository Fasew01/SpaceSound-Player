import 'dart:async';
import 'dart:io' show Platform;

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart' hide RepeatMode;
import 'package:spacesound/core/audio/audio_engine.dart' show ProcessingState;
import 'package:spacesound/core/i18n/generated/app_localizations.dart';
import 'package:spacesound/features/library/presentation/playlist_dialogs.dart';
import 'package:spacesound/shared/motion/spring_motion.dart';
import 'package:spacesound/shared/widgets/artist_link.dart';
import 'package:spacesound/shared/widgets/cover_art.dart';
import 'package:spacesound/features/player/playback_controller.dart';
import 'package:spacesound/features/sources/models/source_track.dart';

/// Compact player above the navigation bar (spec 8.2).
///
/// It keeps the last track while it fades out, so the layout never jumps.
class MiniPlayer extends ConsumerStatefulWidget {
  /// Creates the mini player.
  ///
  /// [android] overrides the platform check in widget tests.
  const MiniPlayer({super.key, this.android});

  /// Forces the Android mini player layout when set.
  final bool? android;

  @override
  ConsumerState<MiniPlayer> createState() => _MiniPlayerState();
}

class _MiniPlayerState extends ConsumerState<MiniPlayer> {
  PlaybackSnapshot? _last;

  @override
  Widget build(BuildContext context) {
    // Point subscription: progress ticks (every ~200 ms) never rebuild the
    // mini player bar. Only the thin progress slot below listens to position.
    final view = ref.watch(
      playbackProvider.select(
        (s) => (
          s.current,
          s.playing,
          s.duration,
          s.processing,
          s.liked,
          s.disliked,
          s.shuffle,
          s.repeat,
          s.volume,
          s.muted,
        ),
      ),
    );
    final current = view.$1;
    final state = PlaybackSnapshot(
      queue: current == null ? const <SourceTrack>[] : <SourceTrack>[current],
      playing: view.$2,
      duration: view.$3,
      processing: view.$4,
      liked: view.$5,
      disliked: view.$6,
      shuffle: view.$7,
      repeat: view.$8,
      volume: view.$9,
      muted: view.$10,
    );
    if (current != null) _last = state;
    final snapshot = current != null ? state : _last;
    final track = snapshot?.current;
    if (snapshot == null || track == null) return const SizedBox.shrink();

    final l10n = AppLocalizations.of(context);
    final colors = Theme.of(context).colorScheme;
    final width = MediaQuery.sizeOf(context).width;
    final android = widget.android ?? (!kIsWeb && Platform.isAndroid);
    // Android has a single compact bar: back, play/pause, forward, like and
    // dislike only, no desktop extras.
    final wide = !android && width >= 900;
    final roomy = width >= 600;
    final narrow = width < 360;
    final barHeight = wide ? 92.0 : (roomy && !android ? 76.0 : 68.0);
    final notifier = ref.read(playbackProvider.notifier);

    return Material(
      color: colors.surfaceContainerHigh,
      child: Stack(
        children: [
          // Background tap area: opens the full player only when no child
          // (artist link, button, progress bar, title, cover) claims the tap.
          Positioned.fill(
            child: GestureDetector(
              key: const ValueKey('mini_open_player'),
              behavior: HitTestBehavior.opaque,
              onTap: () => context.push('/player'),
            ),
          ),
          Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              RepaintBoundary(
                child: _MiniProgressSlot(
                  key: const ValueKey('mini_progress_bar'),
                  trackDuration: track.duration,
                  onSeek: notifier.seek,
                ),
              ),
              SizedBox(
                height: barHeight,
                child: wide
                    ? _buildWide(
                        context,
                        snapshot,
                        track,
                        l10n,
                        colors,
                        notifier,
                      )
                    : _buildCompact(
                        context,
                        snapshot,
                        track,
                        l10n,
                        colors,
                        notifier,
                        roomy: roomy,
                        narrow: narrow,
                        android: android,
                      ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildWide(
    BuildContext context,
    PlaybackSnapshot snapshot,
    SourceTrack track,
    AppLocalizations l10n,
    ColorScheme colors,
    PlaybackController notifier,
  ) {
    final theme = Theme.of(context);
    final smallConstraints = const BoxConstraints.tightFor(
      width: 42,
      height: 42,
    );
    final buttonStyle = IconButton.styleFrom(
      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
    );
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 6),
      child: Row(
        children: [
          Expanded(
            child: Row(
              children: [
                GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: () => context.push('/player'),
                  child: CoverArt(
                    url: track.artworkUrl,
                    artist: track.artist,
                    title: track.title,
                    size: 64,
                    radius: 14,
                  ),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onTap: () => context.push('/player'),
                        child: Text(
                          track.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.titleMedium?.copyWith(
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                      const SizedBox(height: 3),
                      ArtistLink(
                        artist: track.artist,
                        maxLines: 1,
                        style: theme.textTheme.bodyMedium?.copyWith(
                          color: colors.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          SizedBox(
            width: 336,
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                _TransportButton(
                  key: const ValueKey('mini_dislike_button'),
                  icon: snapshot.disliked
                      ? Icons.thumb_down_rounded
                      : Icons.thumb_down_outlined,
                  tooltip: snapshot.disliked
                      ? '${l10n.playerUndislike} (Ctrl+Shift+D)'
                      : '${l10n.playerDislike} (Ctrl+Shift+D)',
                  active: snapshot.disliked,
                  onPressed: notifier.toggleDislike,
                ),
                _TransportButton(
                  icon: Icons.shuffle_rounded,
                  tooltip: 'Shuffle',
                  active: snapshot.shuffle,
                  onPressed: notifier.toggleShuffle,
                ),
                _TransportButton(
                  icon: Icons.skip_previous_rounded,
                  tooltip: '${l10n.playerPrevious} (Ctrl+←)',
                  onPressed: notifier.previous,
                ),
                const SizedBox(width: 4),
                SpringTap(
                  scale: 0.9,
                  child: IconButton.filled(
                    key: const ValueKey('mini_play_button'),
                    tooltip: snapshot.playing
                        ? '${l10n.playerPause} (Space)'
                        : '${l10n.playerPlay} (Space)',
                    iconSize: 30,
                    style: IconButton.styleFrom(
                      shape: const CircleBorder(),
                      fixedSize: const Size(58, 58),
                      padding: EdgeInsets.zero,
                      backgroundColor: colors.primary,
                      foregroundColor: colors.onPrimary,
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    ),
                    icon: Icon(
                      snapshot.playing
                          ? Icons.pause_rounded
                          : Icons.play_arrow_rounded,
                    ),
                    onPressed: notifier.togglePlay,
                  ),
                ),
                const SizedBox(width: 4),
                _TransportButton(
                  icon: Icons.skip_next_rounded,
                  tooltip: '${l10n.playerNext} (Ctrl+→)',
                  onPressed: notifier.next,
                ),
                _TransportButton(
                  icon: snapshot.repeat == RepeatMode.one
                      ? Icons.repeat_one_rounded
                      : Icons.repeat_rounded,
                  tooltip: 'Repeat',
                  active: snapshot.repeat != RepeatMode.off,
                  onPressed: () {
                    final next = switch (snapshot.repeat) {
                      RepeatMode.off => RepeatMode.all,
                      RepeatMode.all => RepeatMode.one,
                      RepeatMode.one => RepeatMode.off,
                    };
                    notifier.setRepeat(next);
                  },
                ),
                _TransportButton(
                  key: const ValueKey('mini_like_button'),
                  icon: snapshot.liked
                      ? Icons.favorite_rounded
                      : Icons.favorite_border_rounded,
                  tooltip: snapshot.liked
                      ? '${l10n.playerUnlike} (L)'
                      : '${l10n.playerLike} (L)',
                  color: snapshot.liked ? colors.error : null,
                  onPressed: notifier.toggleLike,
                ),
              ],
            ),
          ),
          Expanded(
            child: Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                SpringTap(
                  scale: 0.86,
                  child: PlaylistActionButton(
                    track: track,
                    iconSize: 22,
                    visualDensity: VisualDensity.compact,
                    style: buttonStyle,
                    padding: EdgeInsets.zero,
                    constraints: smallConstraints,
                  ),
                ),
                SpringTap(
                  scale: 0.86,
                  child: IconButton(
                    tooltip: l10n.queueTitle,
                    iconSize: 22,
                    visualDensity: VisualDensity.compact,
                    style: buttonStyle,
                    padding: EdgeInsets.zero,
                    constraints: smallConstraints,
                    icon: const Icon(Icons.queue_music_rounded),
                    onPressed: () => context.push('/queue'),
                  ),
                ),
                const SizedBox(width: 4),
                _VolumeControl(
                  volume: snapshot.volume,
                  compact: false,
                  narrow: false,
                  onVolumeChanged: notifier.setVolume,
                  onMuteToggle: notifier.toggleMute,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildCompact(
    BuildContext context,
    PlaybackSnapshot snapshot,
    SourceTrack track,
    AppLocalizations l10n,
    ColorScheme colors,
    PlaybackController notifier, {
    required bool roomy,
    required bool narrow,
    required bool android,
  }) {
    final colors = Theme.of(context).colorScheme;
    final iconSize = android
        ? (roomy ? 30.0 : 28.0)
        : (roomy ? 26.0 : (narrow ? 22.0 : 24.0));
    final playIconSize = android ? (roomy ? 34.0 : 32.0) : iconSize;
    final likeIconSize = android ? (roomy ? 25.0 : 24.0) : iconSize;
    final artistText = TrackArtistLine(track: track, android: android);
    // Android: five comfortable 40-46 dp touch targets; previous/next and
    // play/pause are larger than like/dislike, with clear 24-34 dp glyphs.
    final transportConstraints = android
        ? BoxConstraints.tightFor(
            width: roomy ? 48 : 46,
            height: roomy ? 48 : 46,
          )
        : BoxConstraints.tightFor(
            width: roomy ? 40 : (narrow ? 28 : 32),
            height: roomy ? 40 : 36,
          );
    final reactionConstraints = android
        ? BoxConstraints.tightFor(
            width: roomy ? 42 : 40,
            height: roomy ? 42 : 40,
          )
        : transportConstraints;
    final buttonStyle = IconButton.styleFrom(
      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
    );
    return Padding(
      padding: EdgeInsets.symmetric(
        horizontal: android ? 4 : (roomy ? 12 : (narrow ? 4 : 8)),
      ),
      child: Row(
        children: [
          GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () => context.push('/player'),
            child: CoverArt(
              url: track.artworkUrl,
              artist: track.artist,
              title: track.title,
              size: roomy ? 52 : (narrow ? 36 : 44),
              radius: 10,
            ),
          ),
          SizedBox(width: roomy ? 12 : (narrow ? 4 : 8)),
          Expanded(
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: () => context.push('/player'),
                  child: Text(
                    track.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.bodyLarge?.copyWith(
                      fontWeight: FontWeight.w600,
                      fontSize: roomy ? 16 : 15,
                    ),
                  ),
                ),
                const SizedBox(height: 2),
                artistText,
              ],
            ),
          ),
          const SizedBox(width: 4),
          SpringTap(
            scale: 0.86,
            child: IconButton(
              tooltip: '${l10n.playerPrevious} (Ctrl+←)',
              iconSize: iconSize,
              visualDensity: android
                  ? VisualDensity.standard
                  : VisualDensity.compact,
              style: buttonStyle,
              padding: EdgeInsets.zero,
              constraints: transportConstraints,
              icon: const Icon(Icons.skip_previous_rounded),
              onPressed: notifier.previous,
            ),
          ),
          SpringTap(
            scale: 0.86,
            child: IconButton.filled(
              tooltip: snapshot.playing
                  ? '${l10n.playerPause} (Space)'
                  : '${l10n.playerPlay} (Space)',
              iconSize: playIconSize,
              visualDensity: android
                  ? VisualDensity.standard
                  : VisualDensity.compact,
              style: android
                  ? IconButton.styleFrom(
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      shape: const CircleBorder(),
                      backgroundColor: colors.primary,
                      foregroundColor: colors.onPrimary,
                      padding: EdgeInsets.zero,
                    )
                  : buttonStyle,
              padding: EdgeInsets.zero,
              constraints: transportConstraints,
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
              tooltip: '${l10n.playerNext} (Ctrl+→)',
              iconSize: iconSize,
              visualDensity: android
                  ? VisualDensity.standard
                  : VisualDensity.compact,
              style: buttonStyle,
              padding: EdgeInsets.zero,
              constraints: transportConstraints,
              icon: const Icon(Icons.skip_next_rounded),
              onPressed: notifier.next,
            ),
          ),
          SpringTap(
            scale: 0.86,
            child: IconButton(
              tooltip: snapshot.liked
                  ? '${l10n.playerUnlike} (L)'
                  : '${l10n.playerLike} (L)',
              iconSize: likeIconSize,
              visualDensity: android
                  ? VisualDensity.standard
                  : VisualDensity.compact,
              style: buttonStyle,
              padding: EdgeInsets.zero,
              constraints: reactionConstraints,
              icon: Icon(
                snapshot.liked
                    ? Icons.favorite_rounded
                    : Icons.favorite_border_rounded,
                color: snapshot.liked ? colors.error : null,
              ),
              onPressed: notifier.toggleLike,
            ),
          ),
          SpringTap(
            scale: 0.86,
            child: IconButton(
              tooltip: snapshot.disliked
                  ? '${l10n.playerUndislike} (Ctrl+Shift+D)'
                  : '${l10n.playerDislike} (Ctrl+Shift+D)',
              iconSize: likeIconSize,
              visualDensity: android
                  ? VisualDensity.standard
                  : VisualDensity.compact,
              style: buttonStyle,
              padding: EdgeInsets.zero,
              constraints: reactionConstraints,
              icon: Icon(
                snapshot.disliked
                    ? Icons.thumb_down_rounded
                    : Icons.thumb_down_outlined,
                color: snapshot.disliked ? colors.primary : null,
              ),
              onPressed: notifier.toggleDislike,
            ),
          ),
          if (!android) ...[
            SpringTap(
              scale: 0.86,
              child: PlaylistActionButton(
                track: track,
                iconSize: iconSize,
                visualDensity: android
                    ? VisualDensity.standard
                    : VisualDensity.compact,
                style: buttonStyle,
                padding: EdgeInsets.zero,
                constraints: transportConstraints,
              ),
            ),
            _VolumeControl(
              volume: snapshot.volume,
              compact: !roomy,
              narrow: narrow,
              onVolumeChanged: notifier.setVolume,
              onMuteToggle: notifier.toggleMute,
            ),
          ],
        ],
      ),
    );
  }
}

/// Artist line of the compact mini player.
///
/// On Android a tap must only open the full-screen player, never the artist
/// page, so the line is plain text with a player tap handler.
class TrackArtistLine extends StatelessWidget {
  /// Creates the artist line for [track].
  const TrackArtistLine({
    super.key,
    required this.track,
    required this.android,
  });

  /// Current track.
  final SourceTrack track;

  /// `true` on Android.
  final bool android;

  @override
  Widget build(BuildContext context) {
    final style = Theme.of(context).textTheme.bodySmall
        ?.copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant);
    if (android) {
      return GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () => context.push('/player'),
        child: Text(
          track.artist,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: style,
        ),
      );
    }
    return ArtistLink(artist: track.artist, maxLines: 1, style: style);
  }
}

/// Compact icon button used in the wide transport block.
class _TransportButton extends StatelessWidget {
  const _TransportButton({
    super.key,
    required this.icon,
    required this.tooltip,
    required this.onPressed,
    this.active = false,
    this.color,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback onPressed;
  final bool active;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return SpringTap(
      scale: 0.86,
      child: IconButton(
        tooltip: tooltip,
        iconSize: 23,
        visualDensity: VisualDensity.compact,
        style: IconButton.styleFrom(
          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        ),
        padding: EdgeInsets.zero,
        constraints: const BoxConstraints.tightFor(width: 40, height: 42),
        icon: Icon(icon, color: color ?? (active ? colors.primary : null)),
        onPressed: onPressed,
      ),
    );
  }
}

/// Listens only to position/duration ticks and rebuilds just the bar.
class _MiniProgressSlot extends ConsumerWidget {
  const _MiniProgressSlot({
    super.key,
    required this.trackDuration,
    required this.onSeek,
  });

  final Duration? trackDuration;
  final ValueChanged<Duration> onSeek;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final data = ref.watch(
      playbackProvider.select(
        (s) => (s.position, s.duration, s.processing, s.displayTrack != null),
      ),
    );
    final duration = data.$2 ?? trackDuration;
    final enabled =
        data.$4 &&
        data.$3 != ProcessingState.idle &&
        data.$3 != ProcessingState.loading &&
        duration != null &&
        duration > Duration.zero;
    return _MiniProgressBar(
      position: data.$1,
      duration: duration,
      enabled: enabled,
      onSeek: onSeek,
    );
  }
}

/// Interactive progress bar for the mini player.
///
/// Tap seeks at once; drag previews the position locally and seeks on release.
/// The invisible hit area is 16 px high around a thin 3-5 px line. On hover
/// or drag the bar thickens, shows a thumb dot and a `mm:ss` time label.
class _MiniProgressBar extends StatefulWidget {
  const _MiniProgressBar({
    required this.position,
    required this.duration,
    required this.enabled,
    required this.onSeek,
  });

  final Duration position;
  final Duration? duration;
  final bool enabled;
  final ValueChanged<Duration> onSeek;

  @override
  State<_MiniProgressBar> createState() => _MiniProgressBarState();
}

class _MiniProgressBarState extends State<_MiniProgressBar> {
  double? _dragFraction;
  double? _hoverFraction;
  bool _hovering = false;

  bool get _canSeek =>
      widget.enabled &&
      widget.duration != null &&
      widget.duration!.inMilliseconds > 0;

  double _fractionAt(double dx, double width) {
    if (width <= 0) return 0;
    return (dx / width).clamp(0.0, 1.0);
  }

  void _seekTo(double fraction) {
    final total = widget.duration;
    if (!_canSeek || total == null) return;
    final ms = (fraction * total.inMilliseconds).round();
    widget.onSeek(Duration(milliseconds: ms.clamp(0, total.inMilliseconds)));
  }

  static String _format(Duration value) {
    final minutes = value.inMinutes.remainder(60).toString().padLeft(2, '0');
    final seconds = value.inSeconds.remainder(60).toString().padLeft(2, '0');
    return '$minutes:$seconds';
  }

  @override
  void didUpdateWidget(covariant _MiniProgressBar oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!widget.enabled) {
      _dragFraction = null;
      _hoverFraction = null;
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final total = widget.duration;
    final totalMs = total?.inMilliseconds ?? 0;
    final liveFraction = totalMs <= 0
        ? 0.0
        : (widget.position.inMilliseconds / totalMs).clamp(0.0, 1.0);
    final fraction = (_dragFraction ?? liveFraction).clamp(0.0, 1.0);
    final active = _hovering || _dragFraction != null;
    final lineHeight = active ? 5.0 : 3.0;
    final showLabel = _canSeek && active;
    final labelFraction = _dragFraction ?? _hoverFraction ?? fraction;

    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth;
        return MouseRegion(
          cursor: _canSeek
              ? SystemMouseCursors.click
              : SystemMouseCursors.basic,
          onEnter: (_) => setState(() => _hovering = true),
          onExit: (_) => setState(() {
            _hovering = false;
            _hoverFraction = null;
          }),
          onHover: (event) {
            if (!setStateGuard()) return;
            setState(() {
              _hovering = true;
              _hoverFraction = _fractionAt(event.localPosition.dx, width);
            });
          },
          child: GestureDetector(
            key: const ValueKey('mini_progress_hit'),
            behavior: HitTestBehavior.opaque,
            // The bar always claims the tap, even while it is disabled:
            // a blocked tap must not fall through to the surrounding
            // InkWell. _seekTo no-ops while the track is not ready.
            onTapUp: (details) =>
                _seekTo(_fractionAt(details.localPosition.dx, width)),
            onHorizontalDragStart: _canSeek
                ? (details) {
                    final f = _fractionAt(details.localPosition.dx, width);
                    setState(() {
                      _dragFraction = f;
                      _hoverFraction = f;
                    });
                  }
                : null,
            onHorizontalDragUpdate: _canSeek
                ? (details) {
                    final f = _fractionAt(details.localPosition.dx, width);
                    setState(() {
                      _dragFraction = f;
                      _hoverFraction = f;
                    });
                  }
                : null,
            onHorizontalDragEnd: _canSeek
                ? (_) {
                    final f = _dragFraction;
                    if (f != null) _seekTo(f);
                    setState(() => _dragFraction = null);
                  }
                : null,
            onHorizontalDragCancel: () {
              if (_dragFraction != null) {
                setState(() => _dragFraction = null);
              }
            },
            child: SizedBox(
              height: 16,
              width: double.infinity,
              child: Stack(
                clipBehavior: Clip.none,
                alignment: Alignment.centerLeft,
                children: [
                  Container(
                    height: lineHeight,
                    width: double.infinity,
                    color: colors.surfaceContainerHighest,
                  ),
                  FractionallySizedBox(
                    widthFactor: fraction,
                    child: Container(height: lineHeight, color: colors.primary),
                  ),
                  if (active)
                    Positioned(
                      left: (fraction * width - 5).clamp(
                        0.0,
                        (width - 10).clamp(0.0, double.infinity),
                      ),
                      child: Container(
                        key: const ValueKey('mini_progress_thumb'),
                        width: 10,
                        height: 10,
                        decoration: BoxDecoration(
                          color: colors.primary,
                          shape: BoxShape.circle,
                        ),
                      ),
                    ),
                  if (showLabel && total != null)
                    Positioned(
                      left: (labelFraction * width - 22).clamp(
                        0.0,
                        (width - 44).clamp(0.0, double.infinity),
                      ),
                      top: -20,
                      child: IgnorePointer(
                        child: Container(
                          key: const ValueKey('mini_progress_time'),
                          padding: const EdgeInsets.symmetric(
                            horizontal: 6,
                            vertical: 2,
                          ),
                          decoration: BoxDecoration(
                            color: colors.inverseSurface,
                            borderRadius: BorderRadius.circular(4),
                          ),
                          child: Text(
                            _format(
                              Duration(
                                milliseconds: (labelFraction * totalMs).round(),
                              ),
                            ),
                            style: TextStyle(
                              color: colors.onInverseSurface,
                              fontSize: 10,
                            ),
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  /// A small guard so hover events after dispose never throw in tests.
  bool setStateGuard() => mounted;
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
    this.compact = false,
    this.narrow = false,
  });

  final double volume;
  final Future<void> Function(double) onVolumeChanged;
  final Future<void> Function() onMuteToggle;
  final bool compact;
  final bool narrow;

  @override
  State<_VolumeControl> createState() => _VolumeControlState();
}

class _VolumeControlState extends State<_VolumeControl> {
  final LayerLink _link = LayerLink();
  OverlayEntry? _entry;
  Timer? _hideTimer;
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
    _hideTimer?.cancel();
    _hideTimer = null;
    if (_entry != null) return;
    _entry = OverlayEntry(
      builder: (context) {
        return Consumer(
          builder: (context, ref, _) {
            final volume = ref.watch(
              playbackProvider.select((snapshot) => snapshot.volume),
            );
            final theme = Theme.of(context);
            final colors = theme.colorScheme;
            return Positioned(
              width: 44,
              height: 148,
              child: CompositedTransformFollower(
                link: _link,
                showWhenUnlinked: false,
                targetAnchor: Alignment.topRight,
                followerAnchor: Alignment.bottomRight,
                offset: const Offset(0, -10),
                child: MouseRegion(
                  onEnter: (_) {
                    _hideTimer?.cancel();
                    _hideTimer = null;
                    _hoveringPopup = true;
                  },
                  onExit: (_) {
                    _hoveringPopup = false;
                    _scheduleHide();
                  },
                  child: Material(
                    color: Colors.transparent,
                    child: Container(
                      key: const ValueKey('volume_popup'),
                      width: 44,
                      height: 148,
                      decoration: BoxDecoration(
                        color: const Color(0xF0141824),
                        borderRadius: BorderRadius.circular(22),
                        border: Border.all(
                          color: Colors.white.withValues(alpha: 0.08),
                          width: 1,
                        ),
                        boxShadow: [
                          BoxShadow(
                            color: Colors.black.withValues(alpha: 0.3),
                            blurRadius: 12,
                            offset: const Offset(0, 4),
                          ),
                        ],
                      ),
                      padding: const EdgeInsets.fromLTRB(2, 8, 2, 6),
                      child: Column(
                        children: [
                          SizedBox(
                            height: 16,
                            child: Center(
                              child: FittedBox(
                                fit: BoxFit.scaleDown,
                                child: Text(
                                  '${(volume * 100).round()}%',
                                  key: const ValueKey('volume_percent'),
                                  maxLines: 1,
                                  style: theme.textTheme.labelSmall?.copyWith(
                                    color: Colors.white.withValues(alpha: 0.86),
                                    fontWeight: FontWeight.w600,
                                    fontSize: 10,
                                    fontFeatures: const [
                                      FontFeature.tabularFigures(),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                          ),
                          const SizedBox(height: 2),
                          Expanded(
                            child: RotatedBox(
                              quarterTurns: 3,
                              child: SliderTheme(
                                data: SliderTheme.of(context).copyWith(
                                  trackHeight: 3,
                                  activeTrackColor: colors.primary,
                                  inactiveTrackColor: Colors.white.withValues(
                                    alpha: 0.12,
                                  ),
                                  thumbColor: Colors.white,
                                  overlayColor: colors.primary.withValues(
                                    alpha: 0.14,
                                  ),
                                  thumbShape: const RoundSliderThumbShape(
                                    enabledThumbRadius: 5,
                                  ),
                                  overlayShape: const RoundSliderOverlayShape(
                                    overlayRadius: 10,
                                  ),
                                ),
                                child: Slider(
                                  key: const ValueKey('volume_slider'),
                                  min: 0,
                                  max: 1,
                                  value: volume.clamp(0, 1),
                                  onChanged: (value) {
                                    ref
                                        .read(playbackProvider.notifier)
                                        .setVolume(value);
                                  },
                                ),
                              ),
                            ),
                          ),
                        ],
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
    Overlay.of(context, rootOverlay: true).insert(_entry!);
  }

  void _scheduleHide() {
    _hideTimer?.cancel();
    _hideTimer = Timer(const Duration(milliseconds: 180), () {
      if (!mounted) return;
      if (_hoveringIcon || _hoveringPopup) return;
      _entry?.remove();
      _entry = null;
    });
  }

  @override
  void dispose() {
    _hideTimer?.cancel();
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
        child: Semantics(
          button: true,
          label: 'Volume (↑/↓, M)',
          child: IconButton(
            iconSize: widget.narrow ? 20 : (widget.compact ? 22 : 24),
            visualDensity: VisualDensity.compact,
            style: IconButton.styleFrom(
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            ),
            padding: EdgeInsets.zero,
            constraints: BoxConstraints.tightFor(
              width: widget.compact ? (widget.narrow ? 28 : 32) : 40,
              height: widget.compact ? 36 : 40,
            ),
            icon: Icon(_icon),
            onPressed: widget.onMuteToggle,
          ),
        ),
      ),
    );
  }
}
