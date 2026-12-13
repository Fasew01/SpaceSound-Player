import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:spacesound/core/i18n/generated/app_localizations.dart';
import 'package:spacesound/features/lyrics/lrc_parser.dart';
import 'package:spacesound/features/lyrics/lyrics_providers.dart';
import 'package:spacesound/features/player/playback_controller.dart';
import 'package:spacesound/features/sources/models/source_track.dart';

/// Lyrics from LrcLib with the current line highlighted (spec 8.5).
class LyricsPanel extends ConsumerStatefulWidget {
  /// Creates the panel for [track].
  const LyricsPanel({super.key, required this.track, this.fullscreen = false});

  /// Track that is playing now.
  final SourceTrack track;

  /// Whether the panel is shown in fullscreen mode.
  final bool fullscreen;

  @override
  ConsumerState<LyricsPanel> createState() => _LyricsPanelState();
}

class _LyricsPanelState extends ConsumerState<LyricsPanel> {
  static const double _lineHeight = 64;

  final ScrollController _controller = ScrollController();
  int _highlighted = -1;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final lyrics = ref.watch(lyricsProvider(widget.track));
    final position = ref.watch(
      playbackProvider.select((state) => state.position),
    );
    final theme = Theme.of(context);

    final body = Container(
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
              if (widget.fullscreen)
                TextButton.icon(
                  onPressed: () => Navigator.of(context).pop(),
                  icon: const Icon(Icons.close_rounded),
                  label: Text(l10n.lyricsCollapse),
                )
              else
                IconButton(
                  icon: const Icon(Icons.fullscreen),
                  onPressed: () => showDialog<void>(
                    context: context,
                    builder: (context) => Dialog.fullscreen(
                      child: SafeArea(
                        child: Padding(
                          padding: const EdgeInsets.all(16),
                          child: LyricsPanel(
                            track: widget.track,
                            fullscreen: true,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 8),
          Expanded(
            child: lyrics.when(
              loading: () => const Center(child: CircularProgressIndicator()),
              error: (error, _) => _Message(
                text: l10n.lyricsNotFound,
                onRetry: () => ref.invalidate(lyricsProvider(widget.track)),
              ),
              data: (value) {
                if (value == null || value.isEmpty) {
                  return _Message(text: l10n.lyricsNotFound);
                }
                if (!value.isSynced) {
                  return SingleChildScrollView(
                    child: Text(
                      value.plain ?? '',
                      style: theme.textTheme.bodyMedium,
                    ),
                  );
                }
                return _lines(value.lines, position);
              },
            ),
          ),
        ],
      ),
    );

    if (!widget.fullscreen) return body;

    return PopScope(
      canPop: true,
      child: GestureDetector(
        onVerticalDragEnd: (details) {
          if ((details.primaryVelocity ?? 0) > 300) {
            Navigator.of(context).pop();
          }
        },
        child: body,
      ),
    );
  }

  Widget _lines(List<LyricsLine> lines, Duration position) {
    final theme = Theme.of(context);
    final index = LrcParser.currentIndex(lines, position);
    if (index != _highlighted) {
      _highlighted = index;
      WidgetsBinding.instance.addPostFrameCallback((_) => _scrollTo(index));
    }
    return ListView.builder(
      controller: _controller,
      itemExtent: _lineHeight,
      itemCount: lines.length,
      itemBuilder: (context, i) {
        final active = i == index;
        final distance = index < 0 ? 0 : (i - index).abs();
        final opacity = active
            ? 1.0
            : (distance == 1 ? 0.7 : (distance == 2 ? 0.45 : 0.25));
        final fontSize = active ? 24.0 : (distance == 1 ? 18.0 : 16.0);
        return GestureDetector(
          onTap: () => ref.read(playbackProvider.notifier).seek(lines[i].time),
          child: Align(
            alignment: Alignment.centerLeft,
            child: AnimatedOpacity(
              duration: const Duration(milliseconds: 250),
              opacity: opacity,
              child: AnimatedDefaultTextStyle(
                duration: const Duration(milliseconds: 250),
                curve: Curves.easeOutCubic,
                style: (theme.textTheme.titleMedium ?? const TextStyle())
                    .copyWith(
                      fontSize: fontSize,
                      color: active
                          ? const Color(0xFFFFFFFF)
                          : theme.colorScheme.onSurfaceVariant,
                      fontWeight: active ? FontWeight.w700 : FontWeight.w400,
                    ),
                child: Text(
                  lines[i].text.isEmpty ? '♪' : lines[i].text,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  void _scrollTo(int index) {
    if (!_controller.hasClients || index < 0) return;
    final viewport = _controller.position.viewportDimension;
    final target = (index * _lineHeight - viewport / 2 + _lineHeight / 2).clamp(
      0.0,
      _controller.position.maxScrollExtent,
    );
    _controller.animateTo(
      target,
      duration: const Duration(milliseconds: 400),
      curve: Curves.easeOutCubic,
    );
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
