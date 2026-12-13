import 'dart:math' as math;

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:spacesound/core/i18n/generated/app_localizations.dart';
import 'package:spacesound/features/my_space/domain/match_score.dart';
import 'package:spacesound/features/my_space/presentation/my_space_controller.dart';
import 'package:spacesound/features/player/playback_controller.dart';
import 'package:spacesound/shared/widgets/cover_art.dart';
import 'package:spacesound/shared/widgets/empty_state.dart';
import 'package:spacesound/shared/widgets/screen_body.dart';

/// Start tab: endless recommendation queue with a mood switch (spec 8.3).
class MySpaceScreen extends ConsumerStatefulWidget {
  /// Creates the My Space tab.
  const MySpaceScreen({super.key});

  @override
  ConsumerState<MySpaceScreen> createState() => _MySpaceScreenState();
}

class _MySpaceScreenState extends ConsumerState<MySpaceScreen>
    with SingleTickerProviderStateMixin {
  late final AnimationController _rotation;

  @override
  void initState() {
    super.initState();
    _rotation = AnimationController(
      vsync: this,
      duration: const Duration(seconds: 6),
    );
    Future.microtask(_loadFirstPage);
  }

  void _loadFirstPage() {
    final state = ref.read(mySpaceProvider);
    if (state.tracks.isEmpty && !state.loading) {
      ref.read(mySpaceProvider.notifier).loadMore();
    }
  }

  @override
  void dispose() {
    _rotation.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final state = ref.watch(mySpaceProvider);
    final playing = ref.watch(playbackProvider.select((s) => s.playing));
    if (playing) {
      _rotation.duration = const Duration(seconds: 3);
      if (!_rotation.isAnimating) _rotation.repeat();
    } else {
      _rotation.stop();
      _rotation.value = 0;
    }

    final notifier = ref.read(mySpaceProvider.notifier);

    return ScreenBody(
      title: l10n.navMySpace,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: SegmentedButton<Mood>(
                    showSelectedIcon: false,
                    segments: [
                      ButtonSegment(
                        value: Mood.calm,
                        label: Text(l10n.moodCalm),
                      ),
                      ButtonSegment(
                        value: Mood.energy,
                        label: Text(l10n.moodEnergy),
                      ),
                      ButtonSegment(
                        value: Mood.sad,
                        label: Text(l10n.mySpaceSad),
                      ),
                      ButtonSegment(
                        value: Mood.focus,
                        label: Text(l10n.moodFocus),
                      ),
                      ButtonSegment(
                        value: Mood.night,
                        label: Text(l10n.moodNight),
                      ),
                      ButtonSegment(
                        value: Mood.drive,
                        label: Text(l10n.mySpaceDrive),
                      ),
                    ],
                    selected: {state.mood},
                    onSelectionChanged: (value) =>
                        notifier.setMood(value.first),
                  ),
                ),
              ),
              IconButton(
                tooltip: l10n.mySpaceTune,
                icon: const Icon(Icons.tune),
                onPressed: () => _openTuneSheet(context, state, notifier, l10n),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Expanded(
            child: Center(
              child: AnimatedBuilder(
                animation: _rotation,
                builder: (context, _) {
                  return SizedBox(
                    width: 260,
                    height: 260,
                    child: Stack(
                      alignment: Alignment.center,
                      children: [
                        CustomPaint(
                          size: const Size(260, 260),
                          painter: _BlackHolePainter(
                            progress: _rotation.value,
                            playing: playing,
                            mood: state.mood,
                          ),
                        ),
                        FilledButton(
                          onPressed: () {
                            if (state.tracks.isEmpty) {
                              notifier.loadMore();
                              return;
                            }
                            final track = state.tracks.first;
                            ref
                                .read(playbackProvider.notifier)
                                .playAll(state.tracks, index: 0);
                          },
                          style: FilledButton.styleFrom(
                            minimumSize: const Size(120, 120),
                            shape: const CircleBorder(),
                          ),
                          child: Text(
                            playing ? l10n.mySpacePause : l10n.mySpaceLaunch,
                            textAlign: TextAlign.center,
                          ),
                        ),
                      ],
                    ),
                  );
                },
              ),
            ),
          ),
          const SizedBox(height: 12),
          if (state.tracks.isEmpty)
            Text(l10n.mySpaceEmptyTitle, textAlign: TextAlign.center),
          FilledButton.tonal(
            onPressed: () => _openQueueSheet(context, state, l10n),
            child: Text(l10n.mySpaceQueue),
          ),
        ],
      ),
    );
  }

  void _openTuneSheet(
    BuildContext context,
    MySpaceState state,
    MySpaceController notifier,
    AppLocalizations l10n,
  ) {
    showModalBottomSheet<void>(
      context: context,
      builder: (context) {
        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: SingleChildScrollView(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Настроить волну',
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                  const SizedBox(height: 12),
                  Text(
                    'Характер',
                    style: Theme.of(context).textTheme.labelLarge,
                  ),
                  Wrap(
                    spacing: 8,
                    children: VocalFilter.values.map((v) {
                      final label = switch (v) {
                        VocalFilter.any => l10n.mySpaceAny,
                        VocalFilter.vocal => l10n.mySpaceVocal,
                        VocalFilter.instrumental => l10n.mySpaceInstrumental,
                        VocalFilter.remix => l10n.mySpaceRemix,
                      };
                      return ChoiceChip(
                        label: Text(label),
                        selected: state.vocal == v,
                        onSelected: (_) => notifier.setFilters(vocal: v),
                      );
                    }).toList(),
                  ),
                  const SizedBox(height: 12),
                  Text('Язык', style: Theme.of(context).textTheme.labelLarge),
                  Wrap(
                    spacing: 8,
                    children: LanguageFilter.values.map((v) {
                      final label = switch (v) {
                        LanguageFilter.any => l10n.mySpaceAny,
                        LanguageFilter.ru => l10n.mySpaceRu,
                        LanguageFilter.foreign => l10n.mySpaceForeign,
                      };
                      return ChoiceChip(
                        label: Text(label),
                        selected: state.language == v,
                        onSelected: (_) => notifier.setFilters(language: v),
                      );
                    }).toList(),
                  ),
                  const SizedBox(height: 12),
                  Text(
                    'Знакомость',
                    style: Theme.of(context).textTheme.labelLarge,
                  ),
                  Wrap(
                    spacing: 8,
                    children: Familiarity.values.map((v) {
                      final label = switch (v) {
                        Familiarity.favorites => l10n.mySpaceFavorites,
                        Familiarity.balance => l10n.mySpaceBalance,
                        Familiarity.discover => l10n.mySpaceDiscover,
                      };
                      return ChoiceChip(
                        label: Text(label),
                        selected: state.familiarity == v,
                        onSelected: (_) => notifier.setFilters(familiarity: v),
                      );
                    }).toList(),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  void _openQueueSheet(
    BuildContext context,
    MySpaceState state,
    AppLocalizations l10n,
  ) {
    showModalBottomSheet<void>(
      context: context,
      builder: (context) {
        return ListView.builder(
          itemCount: state.tracks.length,
          itemBuilder: (context, index) {
            final track = state.tracks[index];
            return ListTile(
              leading: CoverArt(url: track.artworkUrl, size: 40),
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
              onTap: () {
                ref
                    .read(playbackProvider.notifier)
                    .playAll(state.tracks, index: index);
                Navigator.pop(context);
              },
            );
          },
        );
      },
    );
  }
}

class _BlackHolePainter extends CustomPainter {
  _BlackHolePainter({
    required this.progress,
    required this.playing,
    required this.mood,
  });

  final double progress;
  final bool playing;
  final Mood mood;

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final radius = size.shortestSide / 2;
    final color = _moodColor(mood);
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 6
      ..color = color.withValues(alpha: 0.8);

    for (var i = 0; i < 3; i++) {
      final r = radius * (0.5 + i * 0.15);
      final start = progress * 2 * math.pi + i * 1.2;
      canvas.drawArc(
        Rect.fromCircle(center: center, radius: r),
        start,
        math.pi * 1.2,
        false,
        paint..color = color.withValues(alpha: 0.7 - i * 0.15),
      );
    }

    final core = Paint()..color = const Color(0xFF000000);
    canvas.drawCircle(center, radius * 0.25, core);
  }

  Color _moodColor(Mood mood) {
    switch (mood) {
      case Mood.calm:
        return const Color(0xFF2196F3);
      case Mood.energy:
        return const Color(0xFFFF9800);
      case Mood.sad:
        return const Color(0xFF3F51B5);
      case Mood.focus:
        return const Color(0xFF009688);
      case Mood.night:
        return const Color(0xFF673AB7);
      case Mood.drive:
        return const Color(0xFFF44336);
    }
  }

  @override
  bool shouldRepaint(covariant _BlackHolePainter oldDelegate) => true;
}
