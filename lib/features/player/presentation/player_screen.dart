import 'dart:io' show Platform;
import 'dart:math' as math;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart' hide RepeatMode;
import 'package:spacesound/core/i18n/generated/app_localizations.dart';
import 'package:spacesound/features/library/presentation/playlist_dialogs.dart';
import 'package:spacesound/features/lyrics/lyrics_panel.dart';
import 'package:spacesound/shared/widgets/artist_link.dart';
import 'package:spacesound/shared/widgets/cover_art.dart';
import 'package:spacesound/shared/widgets/cover_backdrop.dart';
import 'package:spacesound/features/player/playback_controller.dart';
import 'package:spacesound/features/sources/models/source_track.dart';
import 'package:spacesound/shared/motion/spring_motion.dart';
import 'package:spacesound/shared/widgets/empty_state.dart';
import 'package:spacesound/shared/widgets/marquee_text.dart';

/// Opens the unified playback queue as a bottom sheet above the player.
///
/// `useRootNavigator` makes the sheet appear over the fullscreen player on
/// Android, not inside the player route. All queue buttons use this one sheet
/// and it always shows the live unified queue of the player.
void openQueueSheet(BuildContext context) {
  showModalBottomSheet<void>(
    context: context,
    useRootNavigator: true,
    builder: (sheetContext) => const QueueBottomSheet(),
  );
}

/// Bottom sheet with the live unified queue tracks.
class QueueBottomSheet extends ConsumerWidget {
  /// Creates the queue sheet.
  const QueueBottomSheet({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final playback = ref.watch(
      playbackProvider.select((s) => (s.queue, s.index, s.pending)),
    );
    final tracks = playback.$1;
    final currentIndex = playback.$3 ? -1 : playback.$2;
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
                for (var i = 0; i < tracks.length; i++)
                  ListTile(
                    selected: i == currentIndex,
                    leading: CoverArt(
                      url: tracks[i].artworkUrl,
                      artist: tracks[i].artist,
                      title: tracks[i].title,
                      size: 40,
                      radius: 8,
                    ),
                    title: Text(
                      tracks[i].title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    subtitle: ArtistLink(artist: tracks[i].artist, maxLines: 1),
                    onTap: () {
                      ref.read(playbackProvider.notifier).playAt(i);
                      Navigator.of(context).pop();
                    },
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
  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    // Point subscription: position/duration ticks do not rebuild the whole
    // player. Only the small _PlayerProgress widget listens to them.
    final view = ref.watch(
      playbackProvider.select(
        (s) => (
          s.current,
          s.displayTrack,
          s.playing,
          s.duration,
          s.processing,
          s.liked,
          s.disliked,
          s.error,
          s.repeat,
          s.shuffle,
          s.sleepTimer,
          s.sleepTimerRemaining,
          s.wave,
          s.seekSerial,
          s.connectionLost,
          s.pending,
        ),
      ),
    );
    final displayTrack = view.$2;
    final state = PlaybackSnapshot(
      queue: displayTrack == null
          ? const <SourceTrack>[]
          : <SourceTrack>[displayTrack],
      playing: view.$3,
      duration: view.$4,
      processing: view.$5,
      liked: view.$6,
      disliked: view.$7,
      error: view.$8,
      repeat: view.$9,
      shuffle: view.$10,
      sleepTimer: view.$11,
      sleepTimerRemaining: view.$12,
      wave: view.$13,
      seekSerial: view.$14,
      connectionLost: view.$15,
      pending: view.$16,
    );
    final track = state.displayTrack ?? displayTrack;
    final notifier = ref.read(playbackProvider.notifier);
    final colors = Theme.of(context).colorScheme;

    if (track == null && state.pending) {
      return Scaffold(
        appBar: AppBar(title: Text(l10n.playerNowPlaying)),
        body: const Center(child: CircularProgressIndicator()),
      );
    }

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

    final wide = MediaQuery.sizeOf(context).width > 800;

    return Scaffold(
      // Both layouts are full screen with no Material app bar: the wide player
      // floats a collapse button in the corner, the narrow one draws a compact
      // header above the cover ("Now playing" + queue/add actions).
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
                      ),
                    ),
                    Positioned(
                      top: 20,
                      right: 24,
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
            : SafeArea(
                top: true,
                bottom: true,
                // No track key and no switcher: a track change must update
                // the screen in place instead of unmounting and remounting it.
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
  ) {
    final theme = Theme.of(context);
    return LayoutBuilder(
      builder: (context, box) {
        final leftWidth = box.maxWidth * 0.45;
        // Larger cover with breathing room for the overlaid controls. The
        // right column keeps a fixed gap, so lyrics never reach the artwork.
        final cover = math.min(440.0, math.max(180.0, leftWidth - 72));
        return Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 1760),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                Expanded(
                  flex: 45,
                  child: Center(
                    child: SingleChildScrollView(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 24,
                        vertical: 28,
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
                                child: FullscreenLyrics(),
                              ),
                            ),
                          ),
                          const SizedBox(height: 28),
                          Text(
                            track.title,
                            style: theme.textTheme.headlineSmall?.copyWith(
                              fontWeight: FontWeight.w800,
                              color: Colors.white,
                            ),
                            maxLines: 2,
                            textAlign: TextAlign.center,
                            overflow: TextOverflow.ellipsis,
                          ),
                          const SizedBox(height: 6),
                          ArtistLink(
                            artist: track.artist,
                            style: theme.textTheme.bodyLarge?.copyWith(
                              color: Colors.white.withValues(alpha: 0.64),
                            ),
                            maxLines: 1,
                            textAlign: TextAlign.center,
                          ),
                          if (track.album != null &&
                              track.album!.trim().isNotEmpty) ...[
                            const SizedBox(height: 2),
                            AlbumLink(
                              artist: track.artist,
                              album: track.album!,
                              style: theme.textTheme.bodyMedium?.copyWith(
                                color: Colors.white.withValues(alpha: 0.46),
                              ),
                              maxLines: 1,
                              textAlign: TextAlign.center,
                            ),
                          ],
                          const SizedBox(height: 22),
                          RepaintBoundary(
                            child: _PlayerProgress(
                              width: cover,
                              notifier: notifier,
                              sliderTheme: SliderTheme.of(context).copyWith(
                                trackHeight: 3,
                                activeTrackColor: Colors.white,
                                inactiveTrackColor: Colors.white.withValues(
                                  alpha: 0.22,
                                ),
                                thumbColor: Colors.white,
                                overlayColor: Colors.white.withValues(
                                  alpha: 0.12,
                                ),
                                thumbShape: const RoundSliderThumbShape(
                                  enabledThumbRadius: 6,
                                ),
                                overlayShape: const RoundSliderOverlayShape(
                                  overlayRadius: 14,
                                ),
                              ),
                            ),
                          ),
                          if (state.error != null)
                            Padding(
                              padding: const EdgeInsets.only(top: 12),
                              child: Text(
                                state.connectionLost
                                    ? l10n.playerNoConnection
                                    : l10n.playerError,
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
                  flex: 55,
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(36, 28, 48, 28),
                    child: LyricsPanel(track: track, embedded: true),
                  ),
                ),
              ],
            ),
          ),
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
  ) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 2, 16, 10),
      child: Column(
        children: [
          // Compact header above the cover: back, crisp "Now playing" label
          // strictly centered and the two real actions (add to queue, queue)
          // in a right slot balanced by the back slot.
          SizedBox(
            height: 40,
            child: Stack(
              alignment: Alignment.center,
              children: [
                if (Navigator.canPop(context))
                  Align(
                    alignment: Alignment.centerLeft,
                    child: _HeaderIconButton(
                      icon: Icons.arrow_back_rounded,
                      tooltip: l10n.playerMinimize,
                      onPressed: () => context.pop(),
                    ),
                  ),
                Align(
                  alignment: Alignment.center,
                  child: Text(
                    l10n.playerNowPlaying,
                    maxLines: 1,
                    softWrap: false,
                    overflow: TextOverflow.visible,
                    textAlign: TextAlign.center,
                    style: theme.textTheme.titleSmall?.copyWith(
                      fontWeight: FontWeight.w700,
                      letterSpacing: 0.2,
                    ),
                  ),
                ),
                Align(
                  alignment: Alignment.centerRight,
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      PlaylistActionButton(
                        track: track,
                        iconSize: 22,
                        constraints: const BoxConstraints.tightFor(
                          width: 36,
                          height: 36,
                        ),
                        style: IconButton.styleFrom(
                          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        ),
                      ),
                      _HeaderIconButton(
                        icon: Icons.queue_music_rounded,
                        tooltip: l10n.queueTitle,
                        onPressed: () => openQueueSheet(context),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 4),
          // The square cover takes all remaining height, so it stays large
          // and true to its aspect ratio on every phone.
          Expanded(
            child: Center(
              child: AspectRatio(
                aspectRatio: 1,
                child: LayoutBuilder(
                  builder: (context, box) {
                    final side = math.min(box.maxWidth, box.maxHeight);
                    return Center(
                      child: CoverArt(
                        url: track.artworkUrl,
                        artist: track.artist,
                        title: track.title,
                        size: side,
                        radius: 24,
                        memCacheWidth: 512,
                        memCacheHeight: 512,
                      ),
                    );
                  },
                ),
              ),
            ),
          ),
          const SizedBox(height: 12),
          // Title and artist are centered; a long title scrolls smoothly only
          // when it is really wider than the screen.
          MarqueeText(
            track.title,
            key: const ValueKey('player_title_marquee'),
            style: theme.textTheme.headlineSmall,
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 4),
          ArtistLink(
            artist: track.artist,
            style: theme.textTheme.bodyLarge?.copyWith(
              color: colors.onSurfaceVariant,
            ),
            maxLines: 2,
            textAlign: TextAlign.center,
          ),
          if (track.album != null && track.album!.trim().isNotEmpty) ...[
            const SizedBox(height: 2),
            AlbumLink(
              artist: track.artist,
              album: track.album!,
              style: theme.textTheme.bodyMedium?.copyWith(
                color: colors.onSurfaceVariant,
              ),
              maxLines: 2,
              textAlign: TextAlign.center,
            ),
          ],
          const SizedBox(height: 10),
          RepaintBoundary(
            child: _PlayerProgress(notifier: notifier, showTime: true),
          ),
          if (state.error != null)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text(
                state.connectionLost
                    ? l10n.playerNoConnection
                    : l10n.playerError,
                style: TextStyle(color: colors.error),
                textAlign: TextAlign.center,
              ),
            ),
          const SizedBox(height: 6),
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              SpringTap(
                scale: 0.86,
                child: IconButton(
                  tooltip: l10n.playerPrevious,
                  iconSize: 34,
                  icon: const Icon(Icons.skip_previous_rounded),
                  onPressed: notifier.previous,
                ),
              ),
              const SizedBox(width: 14),
              SpringTap(
                scale: 0.86,
                child: IconButton.filled(
                  tooltip: state.playing ? l10n.playerPause : l10n.playerPlay,
                  iconSize: 42,
                  icon: state.pending
                      ? const SizedBox(
                          width: 24,
                          height: 24,
                          child: CircularProgressIndicator(strokeWidth: 2.5),
                        )
                      : _PlayIcon(playing: state.playing, size: 42),
                  onPressed: notifier.togglePlay,
                ),
              ),
              const SizedBox(width: 14),
              SpringTap(
                scale: 0.86,
                child: IconButton(
                  tooltip: l10n.playerNext,
                  iconSize: 34,
                  icon: const Icon(Icons.skip_next_rounded),
                  onPressed: notifier.next,
                ),
              ),
            ],
          ),
          const SizedBox(height: 2),
          // Secondary controls: repeat, shuffle, like, dislike and sleep timer
          // sit together on the player itself instead of the top bar.
          FittedBox(
            fit: BoxFit.scaleDown,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                IconButton(
                  tooltip: 'Repeat',
                  icon: Icon(
                    state.repeat == RepeatMode.one
                        ? Icons.repeat_one_rounded
                        : Icons.repeat_rounded,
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
                  tooltip: 'Shuffle',
                  icon: Icon(
                    Icons.shuffle_rounded,
                    color: state.shuffle ? colors.primary : null,
                  ),
                  onPressed: notifier.toggleShuffle,
                ),
                _LikeButton(
                  liked: state.liked,
                  tooltip: state.liked ? l10n.playerUnlike : l10n.playerLike,
                  color: colors.error,
                  onPressed: notifier.toggleLike,
                ),
                _DislikeButton(
                  disliked: state.disliked,
                  tooltip: state.disliked
                      ? l10n.playerUndislike
                      : l10n.playerDislike,
                  color: colors.primary,
                  onPressed: notifier.toggleDislike,
                ),
                SleepTimerMenu(state: state, notifier: notifier, iconSize: 24),
              ],
            ),
          ),
          const SizedBox(height: 2),
          // Compact three-line lyrics preview; its fixed height frees room for
          // the cover and moves the transport controls lower on screen.
          SizedBox(
            height: 172,
            child: LyricsPanel(track: track, preview: true),
          ),
        ],
      ),
    );
  }
}

/// Formats a duration as `mm:ss` (or `h:mm:ss`).
String formatPlaybackTime(Duration value) {
  final minutes = value.inMinutes.remainder(60).toString().padLeft(2, '0');
  final seconds = value.inSeconds.remainder(60).toString().padLeft(2, '0');
  return value.inHours > 0
      ? '${value.inHours}:$minutes:$seconds'
      : '$minutes:$seconds';
}

/// Progress slider with its own tick subscription and drag state.
///
/// It is wrapped in a [RepaintBoundary] and watches only position and
/// duration, so a 100-200 ms tick never rebuilds the main player layout.
class _PlayerProgress extends ConsumerStatefulWidget {
  const _PlayerProgress({
    required this.notifier,
    this.width,
    this.showTime = false,
    this.sliderTheme,
  });

  final PlaybackController notifier;
  final double? width;
  final bool showTime;
  final SliderThemeData? sliderTheme;

  @override
  ConsumerState<_PlayerProgress> createState() => _PlayerProgressState();
}

class _PlayerProgressState extends ConsumerState<_PlayerProgress> {
  double? _dragSeconds;

  @override
  Widget build(BuildContext context) {
    final data = ref.watch(
      playbackProvider.select(
        (s) => (s.position, s.duration, s.current?.duration),
      ),
    );
    final total = data.$2 ?? data.$3 ?? Duration.zero;
    final maxSeconds = total.inMilliseconds / 1000;
    final seconds = _dragSeconds ?? data.$1.inMilliseconds / 1000;
    final slider = Slider(
      value: seconds.clamp(0, maxSeconds == 0 ? 1 : maxSeconds),
      max: maxSeconds == 0 ? 1 : maxSeconds,
      onChanged: maxSeconds == 0
          ? null
          : (value) => setState(() => _dragSeconds = value),
      onChangeEnd: (value) {
        setState(() => _dragSeconds = null);
        widget.notifier.seek(Duration(milliseconds: (value * 1000).round()));
      },
    );
    final content = Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (widget.sliderTheme != null)
          SliderTheme(data: widget.sliderTheme!, child: slider)
        else
          slider,
        if (widget.showTime)
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(formatPlaybackTime(data.$1)),
              Text(formatPlaybackTime(total)),
            ],
          ),
      ],
    );
    if (widget.width != null) {
      return SizedBox(width: widget.width, child: content);
    }
    return content;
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
    final radius = BorderRadius.circular(24);
    final compact = widget.size < 360;
    final actionSize = compact ? 38.0 : 44.0;
    final playSize = compact ? 54.0 : 70.0;
    final gap = compact ? 6.0 : 10.0;
    final playGap = compact ? 8.0 : 14.0;
    final padding = compact ? 12.0 : 16.0;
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
                    color: Colors.black.withValues(
                      alpha: Platform.isWindows ? 0.32 : 0.48,
                    ),
                    blurRadius: Platform.isWindows ? 20 : 56,
                    offset: Offset(0, Platform.isWindows ? 10 : 24),
                  ),
                ],
              ),
              child: ClipRRect(
                borderRadius: radius,
                child: CoverArt(
                  url: widget.track.artworkUrl,
                  artist: widget.track.artist,
                  title: widget.track.title,
                  size: widget.size,
                  radius: 0,
                  memCacheWidth: 512,
                  memCacheHeight: 512,
                ),
              ),
            ),
            AnimatedOpacity(
              opacity: _hovering ? 1 : 0,
              duration: const Duration(milliseconds: 220),
              curve: Curves.easeOut,
              child: IgnorePointer(
                ignoring: !_hovering,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    borderRadius: radius,
                    gradient: const LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: [Color(0x4D0B0E17), Color(0x990B0E17)],
                    ),
                  ),
                  child: Padding(
                    padding: EdgeInsets.all(padding),
                    child: Stack(
                      children: [
                        Align(
                          alignment: Alignment.topLeft,
                          child: _CoverAction(
                            icon: Icons.subject_rounded,
                            tooltip: l10n.lyricsTitle,
                            size: actionSize,
                            onPressed: widget.onLyrics,
                          ),
                        ),
                        Align(
                          alignment: Alignment.topRight,
                          child: _CoverAction(
                            icon: Icons.queue_music_rounded,
                            tooltip: l10n.queueTitle,
                            size: actionSize,
                            onPressed: () => openQueueSheet(context),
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
                                size: actionSize,
                                color: state.shuffle ? colors.primary : null,
                                onPressed: notifier.toggleShuffle,
                              ),
                              SizedBox(width: gap),
                              _CoverAction(
                                icon: Icons.skip_previous_rounded,
                                tooltip: l10n.playerPrevious,
                                size: actionSize,
                                onPressed: notifier.previous,
                              ),
                              SizedBox(width: playGap),
                              _CoverPlayButton(
                                playing: state.playing,
                                pending: state.pending,
                                size: playSize,
                                tooltip: state.playing
                                    ? l10n.playerPause
                                    : l10n.playerPlay,
                                onPressed: notifier.togglePlay,
                              ),
                              SizedBox(width: playGap),
                              _CoverAction(
                                icon: Icons.skip_next_rounded,
                                tooltip: l10n.playerNext,
                                size: actionSize,
                                onPressed: notifier.next,
                              ),
                              SizedBox(width: gap),
                              _CoverAction(
                                icon: state.repeat == RepeatMode.one
                                    ? Icons.repeat_one_rounded
                                    : Icons.repeat_rounded,
                                tooltip: 'Repeat',
                                size: actionSize,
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
                        Align(
                          alignment: Alignment.bottomRight,
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              _CoverAction(
                                icon: state.disliked
                                    ? Icons.thumb_down_rounded
                                    : Icons.thumb_down_outlined,
                                color: state.disliked ? colors.primary : null,
                                tooltip: state.disliked
                                    ? l10n.playerUndislike
                                    : l10n.playerDislike,
                                size: actionSize,
                                onPressed: notifier.toggleDislike,
                              ),
                              SizedBox(width: gap),
                              _CoverAction(
                                icon: state.liked
                                    ? Icons.favorite_rounded
                                    : Icons.favorite_border_rounded,
                                color: state.liked ? colors.error : null,
                                tooltip: state.liked
                                    ? l10n.playerUnlike
                                    : l10n.playerLike,
                                size: actionSize,
                                onPressed: notifier.toggleLike,
                              ),
                              SizedBox(width: gap),
                              PlaylistActionButton(
                                track: widget.track,
                                iconSize: actionSize * 0.48,
                                padding: EdgeInsets.zero,
                                visualDensity: VisualDensity.compact,
                                constraints: BoxConstraints.tightFor(
                                  width: actionSize,
                                  height: actionSize,
                                ),
                                style: _coverActionStyle(actionSize),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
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

/// Contrasting circular style for controls laid over artwork.
ButtonStyle _coverActionStyle(double size, {Color? foreground}) {
  return ButtonStyle(
    fixedSize: WidgetStatePropertyAll(Size.square(size)),
    minimumSize: WidgetStatePropertyAll(Size.square(size)),
    padding: const WidgetStatePropertyAll(EdgeInsets.zero),
    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
    shape: const WidgetStatePropertyAll(CircleBorder()),
    backgroundColor: WidgetStateProperty.resolveWith((states) {
      if (states.contains(WidgetState.pressed)) {
        return Color.lerp(const Color(0x990B0E17), Colors.white, 0.38)!;
      }
      if (states.contains(WidgetState.hovered)) {
        return Color.lerp(const Color(0x990B0E17), Colors.white, 0.24)!;
      }
      if (states.contains(WidgetState.focused)) {
        return Color.lerp(const Color(0x990B0E17), Colors.white, 0.18)!;
      }
      return const Color(0x990B0E17);
    }),
    foregroundColor: WidgetStateProperty.resolveWith((states) {
      if (states.contains(WidgetState.disabled)) {
        return Colors.white.withValues(alpha: 0.38);
      }
      return foreground ?? Colors.white;
    }),
    side: WidgetStateProperty.resolveWith((states) {
      final hovered =
          states.contains(WidgetState.hovered) ||
          states.contains(WidgetState.pressed) ||
          states.contains(WidgetState.focused);
      return BorderSide(
        color: Colors.white.withValues(alpha: hovered ? 0.44 : 0.16),
      );
    }),
    overlayColor: const WidgetStatePropertyAll(Colors.transparent),
  );
}

/// Small round button used on top of the cover overlay.
class _CoverAction extends StatelessWidget {
  const _CoverAction({
    required this.icon,
    required this.tooltip,
    required this.onPressed,
    this.color,
    this.size = 44,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback onPressed;
  final Color? color;
  final double size;

  @override
  Widget build(BuildContext context) {
    return SpringTap(
      scale: 0.9,
      child: IconButton(
        tooltip: tooltip,
        iconSize: size * 0.48,
        padding: EdgeInsets.zero,
        constraints: BoxConstraints.tightFor(width: size, height: size),
        style: _coverActionStyle(size, foreground: color),
        icon: Icon(icon),
        onPressed: onPressed,
      ),
    );
  }
}

/// Primary play/pause button over the cover with branded hover feedback.
class _CoverPlayButton extends StatelessWidget {
  const _CoverPlayButton({
    required this.playing,
    this.pending = false,
    required this.size,
    required this.tooltip,
    required this.onPressed,
  });

  final bool playing;
  final bool pending;
  final double size;
  final String tooltip;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final base = colors.primary;
    return SpringTap(
      scale: 0.92,
      child: IconButton(
        tooltip: tooltip,
        iconSize: size * 0.46,
        padding: EdgeInsets.zero,
        constraints: BoxConstraints.tightFor(width: size, height: size),
        style: ButtonStyle(
          fixedSize: WidgetStatePropertyAll(Size.square(size)),
          minimumSize: WidgetStatePropertyAll(Size.square(size)),
          padding: const WidgetStatePropertyAll(EdgeInsets.zero),
          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          shape: const WidgetStatePropertyAll(CircleBorder()),
          backgroundColor: WidgetStateProperty.resolveWith((states) {
            if (states.contains(WidgetState.pressed)) {
              return Color.lerp(base, Colors.white, 0.32)!;
            }
            if (states.contains(WidgetState.hovered)) {
              return Color.lerp(base, Colors.white, 0.18)!;
            }
            return base;
          }),
          foregroundColor: WidgetStatePropertyAll(colors.onPrimary),
          overlayColor: WidgetStatePropertyAll(
            colors.onPrimary.withValues(alpha: 0.12),
          ),
          elevation: WidgetStateProperty.resolveWith(
            (states) => states.contains(WidgetState.hovered) ? 10 : 4,
          ),
          shadowColor: WidgetStatePropertyAll(
            Colors.black.withValues(alpha: 0.55),
          ),
        ),
        icon: pending
            ? SizedBox(
                width: size * 0.46,
                height: size * 0.46,
                child: CircularProgressIndicator(
                  strokeWidth: 2.5,
                  color: colors.onPrimary,
                ),
              )
            : AnimatedSwitcher(
                duration: Motion.quick,
                switchInCurve: Motion.spring,
                switchOutCurve: Motion.settle,
                transitionBuilder: (child, animation) =>
                    ScaleTransition(scale: animation, child: child),
                child: Icon(
                  playing ? Icons.pause_rounded : Icons.play_arrow_rounded,
                  key: ValueKey(playing),
                ),
              ),
        onPressed: onPressed,
      ),
    );
  }
}

/// Compact 36 dp action button for the narrow player header.
class _HeaderIconButton extends StatelessWidget {
  const _HeaderIconButton({
    required this.icon,
    required this.tooltip,
    required this.onPressed,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    return IconButton(
      tooltip: tooltip,
      iconSize: 22,
      visualDensity: VisualDensity.compact,
      padding: EdgeInsets.zero,
      constraints: const BoxConstraints.tightFor(width: 36, height: 36),
      style: IconButton.styleFrom(
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      ),
      icon: Icon(icon),
      onPressed: onPressed,
    );
  }
}

/// Sleep timer menu with an inline remaining-time label while active.
class SleepTimerMenu extends StatelessWidget {
  /// Creates the menu.
  const SleepTimerMenu({
    super.key,
    required this.state,
    required this.notifier,
    this.iconSize = 24,
  });

  /// Current playback snapshot with the timer state.
  final PlaybackSnapshot state;

  /// Playback controller that owns the timer.
  final PlaybackController notifier;

  /// Size of the bedtime glyph.
  final double iconSize;

  @override
  Widget build(BuildContext context) {
    final active = state.sleepTimer != SleepTimer.off;
    final remaining = state.sleepTimerRemaining;
    final primary = Theme.of(context).colorScheme.primary;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        PopupMenuButton<SleepTimer>(
          tooltip: 'Sleep timer',
          padding: EdgeInsets.zero,
          iconSize: iconSize,
          icon: Icon(Icons.bedtime_rounded, color: active ? primary : null),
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
        if (remaining != null)
          Padding(
            padding: const EdgeInsets.only(left: 2),
            child: Text(
              _formatSleepRemaining(remaining),
              key: const ValueKey('sleep_timer_remaining'),
              maxLines: 1,
              softWrap: false,
              style: Theme.of(context).textTheme.labelMedium?.copyWith(
                color: primary,
                fontWeight: FontWeight.w700,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ),
      ],
    );
  }
}

String _formatSleepRemaining(Duration value) {
  final total = value.isNegative ? Duration.zero : value;
  final minutes = total.inMinutes.remainder(60).toString().padLeft(2, '0');
  final seconds = total.inSeconds.remainder(60).toString().padLeft(2, '0');
  return total.inHours > 0
      ? '${total.inHours}:$minutes:$seconds'
      : '$minutes:$seconds';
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

/// Thumb-down button: spring press plus a small pop on state change.
class _DislikeButton extends StatelessWidget {
  const _DislikeButton({
    required this.disliked,
    required this.tooltip,
    required this.color,
    required this.onPressed,
  });

  final bool disliked;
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
            disliked ? Icons.thumb_down : Icons.thumb_down_outlined,
            key: ValueKey(disliked),
            color: disliked ? color : null,
          ),
        ),
        onPressed: onPressed,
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
