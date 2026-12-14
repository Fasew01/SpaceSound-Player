import 'package:flutter/rendering.dart' show RenderAbstractViewport;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart' hide RepeatMode;
import 'package:spacesound/core/i18n/generated/app_localizations.dart';
import 'package:spacesound/features/lyrics/lrc_parser.dart';
import 'package:spacesound/features/lyrics/lyrics_providers.dart';
import 'package:spacesound/features/player/playback_controller.dart';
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
  final GlobalKey _activeKey = GlobalKey();
  int _highlighted = -1;
  double? _dragSeconds;

  @override
  void dispose() {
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
    final lyrics = ref.watch(lyricsProvider(currentTrack));
    final position = ref.watch(
      playbackProvider.select((state) => state.position),
    );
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
            child: Text(value.plain ?? '', style: theme.textTheme.bodyMedium),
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
                      onPressed: () => context.push('/queue'),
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
    // The embedded karaoke column and the fullscreen dialog share the large
    // centred style from the desktop reference.
    final karaoke = widget.embedded || widget.fullscreen;
    final index = LrcParser.currentIndex(lines, position);
    if (index != _highlighted) {
      _highlighted = index;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _scrollTo(index, karaoke: karaoke);
      });
    }
    final base = theme.textTheme.titleMedium ?? const TextStyle();
    return ListView.builder(
      controller: _controller,
      physics: const BouncingScrollPhysics(
        parent: AlwaysScrollableScrollPhysics(),
      ),
      itemCount: lines.length,
      itemBuilder: (context, i) {
        final active = i == index;
        final distance = index < 0 ? 0 : (i - index).abs();
        final TextStyle style;
        if (karaoke) {
          style = base.copyWith(
            fontSize: active ? 36 : 30,
            fontWeight: active ? FontWeight.w800 : FontWeight.w700,
            color: active
                ? const Color(0xFFFFFFFF)
                : Colors.white.withValues(alpha: 0.28),
            height: 1.25,
          );
        } else {
          final opacity = active
              ? 1.0
              : (distance == 1 ? 0.7 : (distance == 2 ? 0.45 : 0.25));
          style = base.copyWith(
            fontSize: active ? 27 : (distance == 1 ? 21 : 19),
            fontWeight: active ? FontWeight.w700 : FontWeight.w400,
            color: theme.colorScheme.onSurfaceVariant.withValues(
              alpha: opacity,
            ),
          );
        }
        return GestureDetector(
          key: active ? _activeKey : null,
          onTap: () => ref.read(playbackProvider.notifier).seek(lines[i].time),
          child: Padding(
            padding: EdgeInsets.symmetric(vertical: karaoke ? 12 : 8),
            child: Align(
              alignment: karaoke ? Alignment.center : Alignment.centerLeft,
              child: AnimatedDefaultTextStyle(
                duration: const Duration(milliseconds: 350),
                curve: Curves.easeInOutCubic,
                style: style,
                child: Text(
                  lines[i].text.isEmpty ? '♪' : lines[i].text,
                  textAlign: karaoke ? TextAlign.center : TextAlign.start,
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  void _scrollTo(int index, {required bool karaoke}) {
    if (index < 0) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_controller.hasClients) return;
      final context = _activeKey.currentContext;
      if (context == null) return;
      final box = context.findRenderObject();
      if (box is! RenderBox || !box.attached) return;
      final viewport = RenderAbstractViewport.of(box);
      // Put the active line at 42% from the top for a soft karaoke glide.
      final target = viewport
          .getOffsetToReveal(box, karaoke ? 0.42 : 0.35)
          .offset;
      _controller.animateTo(
        target.clamp(
          _controller.position.minScrollExtent,
          _controller.position.maxScrollExtent,
        ),
        duration: const Duration(milliseconds: 550),
        curve: Curves.easeInOutCubic,
      );
    });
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
