import 'dart:math' as math;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:spacesound/core/i18n/generated/app_localizations.dart';
import 'package:spacesound/features/lyrics/lyrics_panel.dart';
import 'package:spacesound/features/player/playback_controller.dart';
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

    return Scaffold(
      appBar: AppBar(
        title: Text(l10n.playerNowPlaying),
        actions: [
          IconButton(
            tooltip: l10n.playerAddToQueue,
            icon: const Icon(Icons.playlist_add),
            onPressed: () => notifier.enqueue(track),
          ),
          IconButton(
            tooltip: state.liked ? l10n.playerUnlike : l10n.playerLike,
            icon: Icon(
              state.liked ? Icons.favorite : Icons.favorite_border,
              color: state.liked ? colors.error : null,
            ),
            onPressed: notifier.toggleLike,
          ),
        ],
      ),
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 16),
          child: Column(
            children: [
              Expanded(
                flex: 3,
                child: LayoutBuilder(
                  builder: (context, box) {
                    final side = math.min(box.maxWidth, box.maxHeight) * 0.95;
                    return Center(
                      child: SizedBox.square(
                        dimension: side,
                        child: Container(
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(24),
                            gradient: LinearGradient(
                              begin: Alignment.topLeft,
                              end: Alignment.bottomRight,
                              colors: [
                                colors.primaryContainer,
                                colors.surfaceContainer,
                              ],
                            ),
                          ),
                          child: Icon(
                            Icons.album,
                            size: 96,
                            color: colors.primary,
                          ),
                        ),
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
                  IconButton(
                    tooltip: l10n.playerPrevious,
                    iconSize: 36,
                    icon: const Icon(Icons.skip_previous),
                    onPressed: notifier.previous,
                  ),
                  const SizedBox(width: 16),
                  IconButton.filled(
                    tooltip: state.playing ? l10n.playerPause : l10n.playerPlay,
                    iconSize: 44,
                    icon: Icon(state.playing ? Icons.pause : Icons.play_arrow),
                    onPressed: notifier.togglePlay,
                  ),
                  const SizedBox(width: 16),
                  IconButton(
                    tooltip: l10n.playerNext,
                    iconSize: 36,
                    icon: const Icon(Icons.skip_next),
                    onPressed: notifier.next,
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Expanded(flex: 4, child: LyricsPanel(track: track)),
            ],
          ),
        ),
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
