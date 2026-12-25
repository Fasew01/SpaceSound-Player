import 'dart:async';
import 'dart:io' show Platform;
import 'dart:math' as math;
import 'dart:ui';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart' hide RepeatMode;
import 'package:spacesound/core/i18n/generated/app_localizations.dart';
import 'package:spacesound/features/lyrics/lrc_parser.dart';
import 'package:spacesound/features/lyrics/lyrics_backdrop.dart';
import 'package:spacesound/features/lyrics/lyrics_providers.dart';
import 'package:spacesound/features/player/playback_controller.dart';
import 'package:spacesound/features/player/presentation/player_screen.dart';
import 'package:spacesound/shared/motion/spring_motion.dart';
import 'package:spacesound/shared/widgets/cover_art.dart';
import 'package:spacesound/features/sources/models/source_track.dart';

/// Full-screen karaoke overlay bound to the currently playing track.
///
/// The [LyricsPanel] is keyed by [SourceTrack.id], so switching tracks while
/// the overlay is open disposes the old scroll/line state, clears the previous
/// text at once and starts loading lyrics for the new track from the top.
class FullscreenLyrics extends ConsumerWidget {
  /// Creates the overlay.
  const FullscreenLyrics({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final track = ref.watch(
      playbackProvider.select((state) => state.displayTrack),
    );
    if (track == null) return const SizedBox.shrink();
    // No outer padding: the blurred cover backdrop stretches edge-to-edge
    // behind the status and navigation bars; SafeArea keeps content clear of
    // system insets.
    return SizedBox.expand(
      child: LyricsPanel(
        key: ValueKey('fullscreen_lyrics_${track.id}'),
        track: track,
        fullscreen: true,
      ),
    );
  }
}

/// Lyrics from LrcLib with the current line highlighted (spec 8.5).
class LyricsPanel extends ConsumerStatefulWidget {
  /// Creates the panel for [track].
  const LyricsPanel({
    super.key,
    this.track,
    this.fullscreen = false,
    this.embedded = false,
    this.preview = false,
  });

  /// Track that is playing now. When null, follows [playbackProvider].
  final SourceTrack? track;

  /// Whether the panel is shown in fullscreen mode.
  final bool fullscreen;

  /// Whether the panel is embedded in a wide player column.
  final bool embedded;

  /// Compact three-line preview used at the bottom of the narrow player.
  final bool preview;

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
  bool _pendingCenter = true;
  bool _metricsDirty = true;
  double _metricsViewport = 0;
  double _metricsPaddingTop = 0;
  List<double> _lineTops = const <double>[];
  List<double> _lineHeights = const <double>[];
  List<LyricsLine>? _metricsLines;
  final Map<int, _WrappedLyricsLine> _wrapCache = {};
  double? _wrapWidth;
  double? _wrapFontSize;

  @override
  void didUpdateWidget(covariant LyricsPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    final before = oldWidget.track?.id;
    final after = widget.track?.id;
    final modeChanged =
        oldWidget.fullscreen != widget.fullscreen ||
        oldWidget.embedded != widget.embedded ||
        oldWidget.preview != widget.preview;
    if (before != after) {
      _lastTrackId = after;
      _resetTrackState();
    } else if (modeChanged) {
      // The text view switched mode (panel, preview or fullscreen): center
      // the active line again for the current playback position.
      _pendingCenter = true;
      _forceScroll = true;
      _highlighted = -1;
      _metricsDirty = true;
    }
  }

  Future<void> _adjustLyricsOffset(SourceTrack track, double delta) async {
    await ref
        .read(
          lyricsOffsetProvider((title: track.title, artist: track.artist))
              .notifier,
        )
        .adjust(delta);
  }

  void _resetTrackState() {
    _highlighted = -1;
    _forceScroll = false;
    _pendingCenter = true;
    _metricsDirty = true;
    _isUserScrolling = false;
    _wrapCache.clear();
    _lineKeys.clear();
    _scrollIdleTimer?.cancel();
    _scrollIdleTimer = null;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _controller.hasClients) {
        _controller.jumpTo(0);
      }
    });
  }

  @override
  void dispose() {
    _scrollIdleTimer?.cancel();
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final currentTrack =
        widget.track ?? ref.watch(playbackProvider).displayTrack;
    if (currentTrack == null) {
      return const Center(child: CircularProgressIndicator());
    }

    // Reset the view when the track changes, so the text starts at the top.
    if (_lastTrackId != currentTrack.id) {
      _lastTrackId = currentTrack.id;
      _resetTrackState();
    }

    final lyrics = ref.watch(lyricsProvider(currentTrack));
    // More than one LRCLIB record with this title: show the switch button.
    final variantCount =
        ref.watch(lyricsVariantsProvider(currentTrack)).asData?.value.length ??
        0;
    final offsetSeconds = ref.watch(
      lyricsOffsetProvider((
        title: currentTrack.title,
        artist: currentTrack.artist,
      )),
    );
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
              padding: widget.preview
                  ? const EdgeInsets.all(4)
                  : const EdgeInsets.all(16),
              child: Text(
                value.plain ?? '',
                softWrap: true,
                style: theme.textTheme.bodyLarge?.copyWith(
                  fontSize: widget.preview ? 16 : 20,
                  height: widget.preview ? 1.35 : 1.6,
                  color: Colors.white.withValues(alpha: 0.92),
                ),
              ),
            ),
          );
        }
        return _lines(value.lines, position, offsetSeconds);
      },
    );

    if (widget.fullscreen) {
      return _fullscreen(
        context,
        l10n,
        theme,
        body,
        state,
        currentTrack,
        offsetSeconds,
        variantCount,
      );
    }

    if (widget.embedded) {
      return ShaderMask(
        shaderCallback: _fadeShader,
        blendMode: BlendMode.dstIn,
        child: body,
      );
    }

    if (widget.preview) {
      return Container(
        decoration: BoxDecoration(
          color: theme.colorScheme.surfaceContainerLow,
          borderRadius: BorderRadius.circular(16),
        ),
        padding: const EdgeInsets.fromLTRB(12, 4, 6, 6),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SizedBox(
              height: 30,
              child: Row(
                children: [
                  Text(l10n.lyricsTitle, style: theme.textTheme.titleSmall),
                  const Spacer(),
                  if (variantCount > 1)
                    _variantButton(l10n, currentTrack, variantCount),
                  IconButton(
                    iconSize: 18,
                    padding: EdgeInsets.zero,
                    constraints: const BoxConstraints.tightFor(
                      width: 32,
                      height: 30,
                    ),
                    visualDensity: VisualDensity.compact,
                    icon: const Icon(Icons.fullscreen),
                    onPressed: () => showDialog<void>(
                      context: context,
                      builder: (context) =>
                          const Dialog.fullscreen(child: FullscreenLyrics()),
                    ),
                  ),
                ],
              ),
            ),
            Expanded(child: body),
          ],
        ),
      );
    }

    return LayoutBuilder(
      builder: (context, constraints) {
        // On short narrow players the lyrics panel gets only a few dozen
        // pixels; drop the header instead of overflowing the column.
        final compact = constraints.maxHeight < 110;
        return Container(
          decoration: BoxDecoration(
            color: theme.colorScheme.surfaceContainerLow,
            borderRadius: BorderRadius.circular(16),
          ),
          padding: const EdgeInsets.all(12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (!compact) ...[
                Row(
                  children: [
                    Text(l10n.lyricsTitle, style: theme.textTheme.titleSmall),
                    const Spacer(),
                    if (variantCount > 1)
                      _variantButton(l10n, currentTrack, variantCount),
                    IconButton(
                      icon: const Icon(Icons.fullscreen),
                      onPressed: () => showDialog<void>(
                        context: context,
                        builder: (context) =>
                            const Dialog.fullscreen(child: FullscreenLyrics()),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
              ],
              Expanded(child: body),
            ],
          ),
        );
      },
    );
  }

  Widget _variantButton(
    AppLocalizations l10n,
    SourceTrack track,
    int count, {
    double iconSize = 18,
  }) {
    return IconButton(
      key: const ValueKey('lyrics_variant_next'),
      tooltip: l10n.lyricsVariantNext,
      iconSize: iconSize,
      padding: EdgeInsets.zero,
      visualDensity: VisualDensity.compact,
      constraints: const BoxConstraints.tightFor(width: 32, height: 30),
      icon: const Icon(Icons.autorenew_rounded),
      onPressed: () =>
          ref.read(lyricsVariantProvider(track).notifier).next(count),
    );
  }

  Widget _fullscreen(
    BuildContext context,
    AppLocalizations l10n,
    ThemeData theme,
    Widget body,
    PlaybackSnapshot state,
    SourceTrack track,
    double offsetSeconds,
    int variantCount,
  ) {
    final total = state.duration ?? track.duration ?? Duration.zero;
    final maxSeconds = total.inMilliseconds / 1000;
    final seconds = _dragSeconds ?? state.position.inMilliseconds / 1000;
    final colors = theme.colorScheme;
    final notifier = ref.read(playbackProvider.notifier);
    final secondsSuffix = Localizations.localeOf(context).languageCode == 'ru'
        ? 'с'
        : 's';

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
                CoverArt(
                  url: track.artworkUrl,
                  artist: track.artist,
                  title: track.title,
                  size: 40,
                  radius: 8,
                ),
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
                if (variantCount > 1)
                  _variantButton(l10n, track, variantCount, iconSize: 20),
                Container(
                  margin: const EdgeInsets.only(right: 4),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 2,
                    vertical: 0,
                  ),
                  decoration: BoxDecoration(
                    color: Colors.white.withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(999),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      TextButton(
                        key: const ValueKey('lyrics_offset_minus'),
                        style: TextButton.styleFrom(
                          padding: const EdgeInsets.symmetric(horizontal: 2),
                          minimumSize: const Size(0, 20),
                          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        ),
                        onPressed: () => _adjustLyricsOffset(track, -0.5),
                        child: Text(
                          '-0.5$secondsSuffix',
                          style: const TextStyle(fontSize: 11),
                        ),
                      ),
                      Text(
                        '${offsetSeconds.toStringAsFixed(1)}$secondsSuffix',
                        key: const ValueKey('lyrics_offset_value'),
                        style: const TextStyle(fontSize: 11),
                      ),
                      TextButton(
                        key: const ValueKey('lyrics_offset_plus'),
                        style: TextButton.styleFrom(
                          padding: const EdgeInsets.symmetric(horizontal: 2),
                          minimumSize: const Size(0, 20),
                          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        ),
                        onPressed: () => _adjustLyricsOffset(track, 0.5),
                        child: Text(
                          '+0.5$secondsSuffix',
                          style: const TextStyle(fontSize: 11),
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
                // Main transport controls are large and comfortable on a
                // phone; secondary actions sit in their own row below so
                // every button keeps a real 48x48 dp touch target.
                Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    _FullscreenAction(
                      tooltip: l10n.playerPrevious,
                      icon: const Icon(Icons.skip_previous_rounded),
                      iconSize: 30,
                      onPressed: notifier.previous,
                    ),
                    const SizedBox(width: 14),
                    _FullscreenAction(
                      tooltip: state.playing
                          ? l10n.playerPause
                          : l10n.playerPlay,
                      icon: Icon(
                        state.playing
                            ? Icons.pause_rounded
                            : Icons.play_arrow_rounded,
                      ),
                      filled: true,
                      size: 56,
                      iconSize: 34,
                      onPressed: notifier.togglePlay,
                    ),
                    const SizedBox(width: 14),
                    _FullscreenAction(
                      tooltip: l10n.playerNext,
                      icon: const Icon(Icons.skip_next_rounded),
                      iconSize: 30,
                      onPressed: notifier.next,
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                Wrap(
                  alignment: WrapAlignment.center,
                  children: [
                    _FullscreenAction(
                      tooltip: 'Repeat',
                      icon: Icon(
                        state.repeat == RepeatMode.one
                            ? Icons.repeat_one_rounded
                            : Icons.repeat_rounded,
                        color: state.repeat == RepeatMode.off
                            ? null
                            : colors.primary,
                      ),
                      iconSize: 26,
                      onPressed: () {
                        final next = switch (state.repeat) {
                          RepeatMode.off => RepeatMode.all,
                          RepeatMode.all => RepeatMode.one,
                          RepeatMode.one => RepeatMode.off,
                        };
                        notifier.setRepeat(next);
                      },
                    ),
                    _FullscreenAction(
                      tooltip: 'Shuffle',
                      icon: Icon(
                        Icons.shuffle_rounded,
                        color: state.shuffle ? colors.primary : null,
                      ),
                      iconSize: 26,
                      onPressed: notifier.toggleShuffle,
                    ),
                    _FullscreenAction(
                      tooltip: state.liked
                          ? l10n.playerUnlike
                          : l10n.playerLike,
                      icon: Icon(
                        state.liked
                            ? Icons.favorite_rounded
                            : Icons.favorite_border_rounded,
                        color: state.liked ? colors.error : null,
                      ),
                      iconSize: 26,
                      onPressed: notifier.toggleLike,
                    ),
                    _FullscreenAction(
                      tooltip: state.disliked
                          ? l10n.playerUndislike
                          : l10n.playerDislike,
                      icon: Icon(
                        state.disliked
                            ? Icons.thumb_down_rounded
                            : Icons.thumb_down_outlined,
                        color: state.disliked ? colors.primary : null,
                      ),
                      iconSize: 26,
                      onPressed: notifier.toggleDislike,
                    ),
                    _FullscreenAction(
                      tooltip: l10n.queueTitle,
                      icon: const Icon(Icons.queue_music_rounded),
                      iconSize: 26,
                      onPressed: () => openQueueSheet(context),
                    ),
                    SleepTimerMenu(
                      state: state,
                      notifier: notifier,
                      iconSize: 26,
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
        child: LyricsBackdrop(
          track: track,
          child: AnimatedSwitcher(
            duration: Motion.slow,
            switchInCurve: Curves.easeOutCubic,
            switchOutCurve: Curves.easeOutCubic,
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

  Widget _lines(
    List<LyricsLine> lines,
    Duration position,
    double offsetSeconds,
  ) {
    final theme = Theme.of(context);
    final karaoke = widget.embedded || widget.fullscreen;
    _karaokeMode = karaoke;
    final effectivePosition =
        position - Duration(microseconds: (offsetSeconds * 1000000).round());
    final index = LrcParser.currentIndex(lines, effectivePosition);
    final force = _forceScroll;
    if (_pendingCenter) {
      // First appearance, track change or a display-mode switch: land on the
      // active line at once instead of waiting for the next line to start.
      _pendingCenter = false;
      _highlighted = index;
      _forceScroll = false;
      if (index > 0) {
        _isUserScrolling = false;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) {
            _scrollTo(index, karaoke: karaoke, duration: Duration.zero);
          }
        });
      }
    } else if (index != _highlighted || force) {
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
            final bool wideColumn = constraints.maxWidth >= 520;
            final double baseFontSize = widget.preview
                ? 17.0
                : (wideColumn
                      ? 31.0
                      : (constraints.maxWidth >= 600 ? 27.0 : 23.0));
            final double itemVertical = widget.preview ? 8.0 : 22.0;
            _lastViewportHeight = constraints.maxHeight;
            _avgLineHeight = 1.35 * baseFontSize + itemVertical * 2;
            final double topPadding = widget.preview
                ? math.max(0.0, (constraints.maxHeight - _avgLineHeight) / 2)
                : constraints.maxHeight * 0.42;

            // The active line is scaled around its left edge. Reserve room for
            // the full scale so wrapped text never crosses the panel bounds or
            // the cover column on the left.
            const double activeScale = 1.10;
            final double listHorizontal = constraints.maxWidth < 600
                ? 12.0
                : 0.0;
            final double itemHorizontal = constraints.maxWidth < 600
                ? 12.0
                : 8.0;
            final double usableWidth = math.max(
              0.0,
              constraints.maxWidth - listHorizontal * 2 - itemHorizontal * 2,
            );
            final double maxTextWidth = usableWidth / activeScale;
            if (_wrapWidth != maxTextWidth ||
                _wrapFontSize != baseFontSize ||
                !identical(_metricsLines, lines)) {
              _wrapCache.clear();
              _wrapWidth = maxTextWidth;
              _wrapFontSize = baseFontSize;
              _metricsLines = lines;
              _metricsDirty = true;
            }
            final textScaler =
                MediaQuery.maybeTextScalerOf(context) ?? TextScaler.noScaling;
            final textDirection = Directionality.of(context);
            // Every line is wrapped with the maximum active style and width,
            // so weight/scale/colour animations never change line breaks or
            // the item height.
            final layoutStyle = base.copyWith(
              fontFamily: 'Manrope',
              fontSize: baseFontSize,
              height: 1.35,
              fontWeight: FontWeight.w800,
              fontVariations: const [FontVariation('wght', 800)],
              letterSpacing: 0,
            );

            // Exact line geometry for an instant scroll to the active line
            // before the target item is built by the lazy list.
            if (_metricsDirty ||
                _metricsViewport != constraints.maxHeight ||
                _metricsPaddingTop != topPadding) {
              _metricsDirty = false;
              _metricsViewport = constraints.maxHeight;
              _metricsPaddingTop = topPadding;
              final tops = <double>[];
              final heights = <double>[];
              var y = topPadding;
              for (var i = 0; i < lines.length; i++) {
                final rawText = lines[i].text.isEmpty ? '♪' : lines[i].text;
                final wrapped = _wrapCache.putIfAbsent(
                  i,
                  () => _wrapLyricsLine(
                    rawText,
                    layoutStyle,
                    maxTextWidth,
                    textScaler,
                    textDirection,
                  ),
                );
                final height = wrapped.height + itemVertical * 2;
                tops.add(y);
                heights.add(height);
                y += height;
              }
              _lineTops = tops;
              _lineHeights = heights;
            }

            return ListView.builder(
              controller: _controller,
              physics: const BouncingScrollPhysics(
                parent: AlwaysScrollableScrollPhysics(),
              ),
              padding: EdgeInsets.symmetric(
                vertical: topPadding,
                horizontal: listHorizontal,
              ),
              itemCount: lines.length,
              itemBuilder: (context, i) {
                final baseStyle = base.copyWith(
                  fontFamily: 'Manrope',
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
                    ? activeScale
                    : (dist == 1 ? 0.94 : 0.88);
                final double weightValue = karaoke
                    ? (dist == 0 ? 800 : (dist == 1 ? 600 : 500))
                    : 600;
                final fontWeight = switch (weightValue.round()) {
                  >= 800 => FontWeight.w800,
                  >= 600 => FontWeight.w600,
                  _ => FontWeight.w500,
                };

                final rawText = lines[i].text.isEmpty ? '♪' : lines[i].text;
                final wrapped = _wrapCache.putIfAbsent(
                  i,
                  () => _wrapLyricsLine(
                    rawText,
                    layoutStyle,
                    maxTextWidth,
                    textScaler,
                    textDirection,
                  ),
                );

                return GestureDetector(
                  key: _keyFor(i),
                  onTap: () =>
                      ref.read(playbackProvider.notifier).seek(lines[i].time),
                  child: Padding(
                    padding: EdgeInsets.symmetric(
                      vertical: itemVertical,
                      horizontal: itemHorizontal,
                    ),
                    child: Align(
                      alignment: Alignment.centerLeft,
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
                            fontWeight: fontWeight,
                            fontVariations: [
                              FontVariation('wght', weightValue),
                            ],
                            letterSpacing: dist == 0 ? -0.2 : 0,
                            color: color,
                          );
                          final line = SizedBox(
                            width: maxTextWidth,
                            height: wrapped.height,
                            child: AnimatedScale(
                              scale: targetScale,
                              alignment: Alignment.centerLeft,
                              duration: const Duration(milliseconds: 750),
                              curve: Curves.easeInOutCubic,
                              child: AnimatedDefaultTextStyle(
                                duration: const Duration(milliseconds: 750),
                                curve: Curves.easeInOutCubic,
                                style: style,
                                child: Column(
                                  mainAxisSize: MainAxisSize.min,
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    for (final wrappedLine in wrapped.lines)
                                      Text(
                                        wrappedLine,
                                        maxLines: 1,
                                        softWrap: false,
                                        overflow: TextOverflow.visible,
                                        textAlign: karaoke
                                            ? TextAlign.left
                                            : TextAlign.start,
                                      ),
                                  ],
                                ),
                              ),
                            ),
                          );
                          // Windows skips the per-line blur pass to save GPU
                          // while games are running.
                          return Platform.isWindows
                              ? line
                              : ImageFiltered(
                                  imageFilter: ImageFilter.blur(
                                    sigmaX: blurSigma,
                                    sigmaY: blurSigma,
                                  ),
                                  child: line,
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

  _WrappedLyricsLine _wrapLyricsLine(
    String text,
    TextStyle style,
    double maxWidth,
    TextScaler textScaler,
    TextDirection direction,
  ) {
    bool fits(String candidate) {
      final painter = TextPainter(
        text: TextSpan(text: candidate, style: style),
        textDirection: direction,
        textScaler: textScaler,
        maxLines: 1,
      )..layout();
      final width = painter.width;
      painter.dispose();
      return width <= maxWidth + 0.5;
    }

    final words = text
        .split(RegExp(r'\s+'))
        .where((word) => word.isNotEmpty)
        .toList(growable: false);
    final lines = <String>[];
    if (words.isEmpty) {
      lines.add('');
    } else {
      var current = words.first;
      for (var i = 1; i < words.length; i++) {
        final candidate = '$current ${words[i]}';
        if (fits(candidate)) {
          current = candidate;
        } else {
          lines.add(current);
          current = words[i];
        }
      }
      lines.add(current);
    }
    // Measure each wrapped line with the maximum active style, so the
    // reserved height matches the rendered paragraphs and never jumps when
    // the weight or scale animates.
    var height = 0.0;
    for (final line in lines) {
      final painter = TextPainter(
        text: TextSpan(text: line, style: style),
        textDirection: direction,
        textScaler: textScaler,
        maxLines: 1,
      )..layout();
      height += painter.height;
      painter.dispose();
    }
    if (lines.isEmpty) {
      height = (style.fontSize ?? 23) * (style.height ?? 1.35);
    }
    return _WrappedLyricsLine(
      lines: List<String>.unmodifiable(lines),
      height: height + 0.5,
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
    if (!_controller.hasClients) return;
    final position = _controller.position;
    final double viewportHeight = position.viewportDimension > 0
        ? position.viewportDimension
        : _lastViewportHeight;
    final double avgLineHeight = _avgLineHeight;
    if (avgLineHeight <= 0 || viewportHeight <= 0) return;
    final double target;
    if (index < _lineTops.length && index < _lineHeights.length) {
      target = _lineTops[index] + _lineHeights[index] / 2 - viewportHeight / 2;
    } else {
      final double paddingTop = _metricsPaddingTop > 0
          ? _metricsPaddingTop
          : (widget.preview
                ? math.max(0.0, (viewportHeight - avgLineHeight) / 2)
                : viewportHeight * 0.42);
      target =
          paddingTop +
          index * avgLineHeight +
          avgLineHeight / 2 -
          viewportHeight / 2;
    }
    final clamped = target.clamp(
      position.minScrollExtent,
      position.maxScrollExtent,
    );
    if (duration == Duration.zero) {
      _controller.jumpTo(clamped);
      // The target line is built now: center it exactly with its real box.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || !_controller.hasClients) return;
        final lineCtx = _keyFor(index).currentContext;
        if (lineCtx != null) {
          Scrollable.ensureVisible(
            lineCtx,
            alignment: 0.5,
            duration: Duration.zero,
          );
        }
      });
      return;
    }
    _controller.animateTo(
      clamped,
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

/// Small round action button used in the fullscreen lyrics control row.
class _FullscreenAction extends StatelessWidget {
  const _FullscreenAction({
    required this.tooltip,
    required this.icon,
    required this.onPressed,
    this.filled = false,
    this.iconSize = 26,
    this.size = 48,
  });

  final String tooltip;
  final Widget icon;
  final VoidCallback onPressed;
  final bool filled;
  final double iconSize;
  final double size;

  @override
  Widget build(BuildContext context) {
    final style = IconButton.styleFrom(
      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      padding: EdgeInsets.zero,
    );
    final constraints = BoxConstraints.tightFor(width: size, height: size);
    if (filled) {
      return IconButton.filled(
        tooltip: tooltip,
        iconSize: iconSize,
        style: style,
        padding: EdgeInsets.zero,
        constraints: constraints,
        icon: icon,
        onPressed: onPressed,
      );
    }
    return IconButton(
      tooltip: tooltip,
      iconSize: iconSize,
      style: style,
      padding: EdgeInsets.zero,
      constraints: constraints,
      icon: icon,
      onPressed: onPressed,
    );
  }
}

final class _WrappedLyricsLine {
  const _WrappedLyricsLine({required this.lines, required this.height});

  final List<String> lines;
  final double height;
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
