import 'dart:async';
import 'dart:ui';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart' hide RepeatMode;
import 'package:spacesound/core/i18n/generated/app_localizations.dart';
import 'package:spacesound/features/lyrics/lrc_parser.dart';
import 'package:spacesound/features/lyrics/lyrics_providers.dart';
import 'package:spacesound/features/player/playback_controller.dart';
import 'package:spacesound/features/player/presentation/player_screen.dart';
import 'package:spacesound/shared/motion/spring_motion.dart';
import 'package:spacesound/shared/widgets/cover_art.dart';
import 'package:spacesound/shared/widgets/cover_backdrop.dart';
import 'package:spacesound/features/sources/models/source_track.dart';

/// Lyrics from LrcLib with the current line highlighted (spec 8.5).
class LyricsPanel extends ConsumerStatefulWidget {
  /// Creates the panel for [track].
  const LyricsPanel({
    super.key,
    this.track,
    this.fullscreen = false,
    this.embedded = false,
  });

  /// Track that is playing now. When null, follows [playbackProvider].
  final SourceTrack? track;

  /// Whether the panel is shown in fullscreen mode.
  final bool fullscreen;

  /// Whether the panel is embedded in a wide player column.
  final bool embedded;

  @override
  ConsumerState<LyricsPanel> createState() => _LyricsPanelState();
}

class _LyricsPanelState extends ConsumerState<LyricsPanel> {
  final ScrollController _controller = ScrollController();
  final Map<int, GlobalObjectKey> _lineKeys = {};
  double _avgLineHeight = 0;
  double _lastViewportHeight = 0;
  int _highlighted = -1;
  int _lastSeekSerial = 0;
  bool _forceScroll = false;
  double? _dragSeconds;
  bool _isUserScrolling = false;
  Timer? _scrollIdleTimer;
  bool _karaokeMode = false;
  String? _lastTrackId;

  @override
  void dispose() {
    _scrollIdleTimer?.cancel();
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final currentTrack = widget.track ?? ref.watch(playbackProvider).current;
    if (currentTrack == null) {
      return const Center(child: CircularProgressIndicator());
    }

    // Reset the view when the track changes, so the text starts at the top.
    if (_lastTrackId != currentTrack.id) {
      _lastTrackId = currentTrack.id;
      _highlighted = -1;
      _forceScroll = false;
      _isUserScrolling = false;
      _scrollIdleTimer?.cancel();
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _controller.hasClients) {
          _controller.jumpTo(0);
        }
      });
    }

    final lyrics = ref.watch(lyricsProvider(currentTrack));
    final position = ref.watch(
      playbackProvider.select((state) => state.position),
    );
    final seekSerial = ref.watch(
      playbackProvider.select((state) => state.seekSerial),
    );
    if (seekSerial != _lastSeekSerial) {
      _lastSeekSerial = seekSerial;
      // A manual seek overrides the manual-scroll pause and forces the line
      // for the new position to be highlighted and centered at once.
      _isUserScrolling = false;
      _scrollIdleTimer?.cancel();
      _scrollIdleTimer = null;
      _highlighted = -1;
      _forceScroll = true;
    }
    final theme = Theme.of(context);
    final state = ref.watch(playbackProvider);

    final body = lyrics.when(
      loading: () => const Center(child: CircularProgressIndicator()),
      error: (error, _) => _Message(
        text: l10n.lyricsNotFound,
        onRetry: () => ref.invalidate(lyricsProvider(currentTrack)),
      ),
      data: (value) {
        if (value == null || value.isEmpty) {
          return _Message(text: l10n.lyricsNotFound);
        }
        if (!value.isSynced) {
          return SingleChildScrollView(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Text(
                value.plain ?? '',
                softWrap: true,
                style: theme.textTheme.bodyLarge?.copyWith(
                  fontSize: 20,
                  height: 1.6,
                  color: Colors.white.withValues(alpha: 0.92),
                ),
              ),
            ),
          );
        }
        return _lines(value.lines, position);
      },
    );

    if (widget.fullscreen) {
      return _fullscreen(context, l10n, theme, body, state, currentTrack);
    }

    if (widget.embedded) {
      return ShaderMask(
        shaderCallback: _fadeShader,
        blendMode: BlendMode.dstIn,
        child: body,
      );
    }

    return Container(
      decoration: BoxDecoration(
        color: theme.colorScheme.surfaceContainerLow,
        borderRadius: BorderRadius.circular(16),
      ),
      padding: const EdgeInsets.all(12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Text(l10n.lyricsTitle, style: theme.textTheme.titleSmall),
              const Spacer(),
              IconButton(
                icon: const Icon(Icons.fullscreen),
                onPressed: () => showDialog<void>(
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
            ],
          ),
          const SizedBox(height: 8),
          Expanded(child: body),
        ],
      ),
    );
  }

  Widget _fullscreen(
    BuildContext context,
    AppLocalizations l10n,
    ThemeData theme,
    Widget body,
    PlaybackSnapshot state,
    SourceTrack track,
  ) {
    final total = state.duration ?? track.duration ?? Duration.zero;
    final maxSeconds = total.inMilliseconds / 1000;
    final seconds = _dragSeconds ?? state.position.inMilliseconds / 1000;
    final colors = theme.colorScheme;
    final notifier = ref.read(playbackProvider.notifier);

    final content = SafeArea(
      top: true,
      bottom: true,
      key: ValueKey(track.id),
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
            child: Row(
              children: [
                CoverArt(url: track.artworkUrl, size: 40, radius: 8),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        track.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.titleMedium,
                      ),
                      Text(
                        track.artist,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: colors.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
                IconButton(
                  icon: const Icon(Icons.keyboard_arrow_down_rounded),
                  onPressed: () => Navigator.of(context).pop(),
                ),
              ],
            ),
          ),
          Expanded(
            child: ShaderMask(
              shaderCallback: _fadeShader,
              blendMode: BlendMode.dstIn,
              child: body,
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
            child: Column(
              children: [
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
                const SizedBox(height: 8),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                  children: [
                    IconButton(
                      tooltip: l10n.playerPrevious,
                      icon: const Icon(Icons.skip_previous),
                      onPressed: notifier.previous,
                    ),
                    IconButton.filled(
                      tooltip: state.playing
                          ? l10n.playerPause
                          : l10n.playerPlay,
                      iconSize: 44,
                      icon: Icon(
                        state.playing ? Icons.pause : Icons.play_arrow,
                      ),
                      onPressed: notifier.togglePlay,
                    ),
                    IconButton(
                      tooltip: l10n.playerNext,
                      icon: const Icon(Icons.skip_next),
                      onPressed: notifier.next,
                    ),
                    IconButton(
                      tooltip: 'Repeat',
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
                      tooltip: 'Shuffle',
                      icon: Icon(
                        Icons.shuffle,
                        color: state.shuffle ? colors.primary : null,
                      ),
                      onPressed: notifier.toggleShuffle,
                    ),
                    IconButton(
                      tooltip: state.liked
                          ? l10n.playerUnlike
                          : l10n.playerLike,
                      icon: Icon(
                        state.liked ? Icons.favorite : Icons.favorite_border,
                        color: state.liked ? colors.error : null,
                      ),
                      onPressed: notifier.toggleLike,
                    ),
                    IconButton(
                      tooltip: l10n.queueTitle,
                      icon: const Icon(Icons.queue_music),
                      onPressed: () => openQueueSheet(context),
                    ),
                    PopupMenuButton<SleepTimer>(
                      tooltip: 'Sleep timer',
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
        ],
      ),
    );

    return PopScope(
      canPop: true,
      child: GestureDetector(
        onVerticalDragEnd: (details) {
          if ((details.primaryVelocity ?? 0) > 300) {
            Navigator.of(context).pop();
          }
        },
        child: CoverBackdrop(
          url: track.artworkUrl,
          child: AnimatedSwitcher(
            duration: Motion.slow,
            switchInCurve: Motion.spring,
            switchOutCurve: Motion.settle,
            child: content,
          ),
        ),
      ),
    );
  }

  Shader _fadeShader(Rect bounds) {
    return const LinearGradient(
      begin: Alignment.topCenter,
      end: Alignment.bottomCenter,
      colors: [
        Colors.transparent,
        Colors.white,
        Colors.white,
        Colors.transparent,
      ],
      stops: [0.0, 0.08, 0.92, 1.0],
    ).createShader(bounds);
  }

  Widget _lines(List<LyricsLine> lines, Duration position) {
    final theme = Theme.of(context);
    final karaoke = widget.embedded || widget.fullscreen;
    _karaokeMode = karaoke;
    final index = LrcParser.currentIndex(lines, position);
    final force = _forceScroll;
    if (index != _highlighted || force) {
      _highlighted = index;
      if ((force || !_isUserScrolling) && index >= 0) {
        _forceScroll = false;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) {
            _scrollTo(
              index,
              karaoke: karaoke,
              duration: force
                  ? const Duration(milliseconds: 350)
                  : const Duration(milliseconds: 750),
            );
          }
        });
      }
    }

    final base = theme.textTheme.titleMedium ?? const TextStyle();
    return NotificationListener<UserScrollNotification>(
      onNotification: (notification) {
        _enterManualScroll();
        return false;
      },
      child: Listener(
        onPointerSignal: (event) {
          _enterManualScroll();
        },
        child: LayoutBuilder(
          builder: (context, constraints) {
            final double baseFontSize = constraints.maxWidth >= 600
                ? 27.0
                : 23.0;
            _lastViewportHeight = constraints.maxHeight;
            _avgLineHeight = 1.35 * baseFontSize + 44;
            return ListView.builder(
              controller: _controller,
              physics: const BouncingScrollPhysics(
                parent: AlwaysScrollableScrollPhysics(),
              ),
              padding: EdgeInsets.symmetric(
                vertical: constraints.maxHeight * 0.42,
                horizontal: constraints.maxWidth < 600 ? 16 : 0,
              ),
              itemCount: lines.length,
              itemBuilder: (context, i) {
                final baseStyle = base.copyWith(
                  fontSize: baseFontSize,
                  height: 1.35,
                );

                // Target blur, opacity and scale for this line,
                // relative to the active line index.
                final int activeIndex = index >= 0 ? index : 0;
                final int dist = (i - activeIndex).abs();
                double targetBlur;
                double targetOpacity;
                if (_isUserScrolling) {
                  targetBlur = 0.0;
                  targetOpacity = 0.85;
                } else {
                  switch (dist) {
                    case 0:
                      targetBlur = 0.0;
                      targetOpacity = 1.0;
                      break;
                    case 1:
                      targetBlur = 0.75;
                      targetOpacity = 0.72;
                      break;
                    case 2:
                      targetBlur = 1.55;
                      targetOpacity = 0.50;
                      break;
                    default:
                      targetBlur = 2.45;
                      targetOpacity = 0.34;
                      break;
                  }
                }
                final double targetScale = dist == 0
                    ? 1.10
                    : (dist == 1 ? 0.94 : 0.88);

                return GestureDetector(
                  key: _keyFor(i),
                  onTap: () =>
                      ref.read(playbackProvider.notifier).seek(lines[i].time),
                  child: Padding(
                    padding: EdgeInsets.symmetric(
                      vertical: 22,
                      horizontal: constraints.maxWidth < 600 ? 16 : 0,
                    ),
                    child: Align(
                      alignment: karaoke
                          ? Alignment.center
                          : Alignment.centerLeft,
                      child: TweenAnimationBuilder<double>(
                        tween: Tween<double>(end: 1.0),
                        duration: const Duration(milliseconds: 750),
                        curve: Curves.easeInOutCubic,
                        builder: (context, animated, child) {
                          final blurSigma = 2.8 + (targetBlur - 2.8) * animated;
                          final opacity =
                              0.5 + (targetOpacity - 0.5) * animated;
                          final color =
                              (karaoke
                                      ? Colors.white
                                      : theme.colorScheme.onSurface)
                                  .withValues(alpha: opacity);
                          final style = baseStyle.copyWith(
                            fontWeight: FontWeight.w600,
                            color: color,
                          );
                          return ImageFiltered(
                            imageFilter: ImageFilter.blur(
                              sigmaX: blurSigma,
                              sigmaY: blurSigma,
                            ),
                            child: AnimatedScale(
                              scale: targetScale,
                              duration: const Duration(milliseconds: 750),
                              curve: Curves.easeInOutCubic,
                              child: AnimatedDefaultTextStyle(
                                duration: const Duration(milliseconds: 750),
                                curve: Curves.easeInOutCubic,
                                style: style,
                                child: Text(
                                  lines[i].text.isEmpty ? '♪' : lines[i].text,
                                  softWrap: true,
                                  textAlign: karaoke
                                      ? TextAlign.center
                                      : TextAlign.start,
                                ),
                              ),
                            ),
                          );
                        },
                      ),
                    ),
                  ),
                );
              },
            );
          },
        ),
      ),
    );
  }

  void _enterManualScroll() {
    if (!_isUserScrolling) {
      setState(() => _isUserScrolling = true);
    }
    _scrollIdleTimer?.cancel();
    _scrollIdleTimer = Timer(const Duration(milliseconds: 2750), () {
      if (!mounted) return;
      setState(() => _isUserScrolling = false);
      if (_highlighted >= 0) {
        _scrollTo(_highlighted, karaoke: _karaokeMode);
      }
    });
  }

  GlobalObjectKey _keyFor(int index) =>
      _lineKeys.putIfAbsent(index, () => GlobalObjectKey('lyric_line_$index'));

  void _scrollTo(
    int index, {
    required bool karaoke,
    Duration duration = const Duration(milliseconds: 750),
  }) {
    if (index < 0) return;
    final ctx = _keyFor(index).currentContext;
    if (ctx != null) {
      Scrollable.ensureVisible(
        ctx,
        alignment: 0.5,
        duration: duration,
        curve: Curves.easeInOutCubic,
      );
      return;
    }
    final double avgLineHeight = _avgLineHeight;
    final double viewportHeight = _lastViewportHeight;
    if (avgLineHeight <= 0 || viewportHeight <= 0) return;
    final double target =
        index * avgLineHeight + avgLineHeight / 2 - viewportHeight / 2;
    if (!_controller.hasClients) return;
    _controller.animateTo(
      target.clamp(
        _controller.position.minScrollExtent,
        _controller.position.maxScrollExtent,
      ),
      duration: duration,
      curve: Curves.easeInOutCubic,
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

class _Message extends StatelessWidget {
  const _Message({required this.text, this.onRetry});

  final String text;
  final VoidCallback? onRetry;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(text, textAlign: TextAlign.center),
          if (onRetry != null) ...[
            const SizedBox(height: 8),
            FilledButton.tonal(
              onPressed: onRetry,
              child: Text(l10n.searchRetry),
            ),
          ],
        ],
      ),
    );
  }
}
