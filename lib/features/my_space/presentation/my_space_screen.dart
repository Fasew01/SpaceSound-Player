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
      backgroundColor: const Color(0xFF0B0E17),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (context) {
        return StatefulBuilder(
          builder: (context, setSheetState) {
            final current = ref.watch(mySpaceProvider);
            return SafeArea(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: SingleChildScrollView(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        l10n.mySpaceTune,
                        style: Theme.of(context).textTheme.titleLarge,
                      ),
                      const SizedBox(height: 16),
                      _FilterGroup(
                        title: '����������',
                        children: Mood.values.map((m) {
                          final label = switch (m) {
                            Mood.calm => l10n.moodCalm,
                            Mood.energy => l10n.moodEnergy,
                            Mood.sad => l10n.mySpaceSad,
                            Mood.focus => l10n.moodFocus,
                            Mood.night => l10n.moodNight,
                            Mood.drive => l10n.mySpaceDrive,
                          };
                          return _NeonChip(
                            label: label,
                            selected: current.mood == m,
                            onTap: () async {
                              await notifier.setMood(m);
                              setSheetState(() {});
                            },
                          );
                        }).toList(),
                      ),
                      const SizedBox(height: 12),
                      _FilterGroup(
                        title: '��������',
                        children: VocalFilter.values.map((v) {
                          final label = switch (v) {
                            VocalFilter.any => l10n.mySpaceAny,
                            VocalFilter.vocal => l10n.mySpaceVocal,
                            VocalFilter.instrumental =>
                              l10n.mySpaceInstrumental,
                            VocalFilter.remix => l10n.mySpaceRemix,
                          };
                          return _NeonChip(
                            label: label,
                            selected: current.vocal == v,
                            onTap: () async {
                              await notifier.setFilters(vocal: v);
                              setSheetState(() {});
                            },
                          );
                        }).toList(),
                      ),
                      const SizedBox(height: 12),
                      _FilterGroup(
                        title: '����',
                        children: LanguageFilter.values.map((v) {
                          final label = switch (v) {
                            LanguageFilter.any => l10n.mySpaceAny,
                            LanguageFilter.ru => l10n.mySpaceRu,
                            LanguageFilter.foreign => l10n.mySpaceForeign,
                          };
                          return _NeonChip(
                            label: label,
                            selected: current.language == v,
                            onTap: () async {
                              await notifier.setFilters(language: v);
                              setSheetState(() {});
                            },
                          );
                        }).toList(),
                      ),
                      const SizedBox(height: 12),
                      _FilterGroup(
                        title: '����������',
                        children: Familiarity.values.map((v) {
                          final label = switch (v) {
                            Familiarity.favorites => l10n.mySpaceFavorites,
                            Familiarity.balance => l10n.mySpaceBalance,
                            Familiarity.discover => l10n.mySpaceDiscover,
                          };
                          return _NeonChip(
                            label: label,
                            selected: current.familiarity == v,
                            onTap: () async {
                              await notifier.setFilters(familiarity: v);
                              setSheetState(() {});
                            },
                          );
                        }).toList(),
                      ),
                      const SizedBox(height: 20),
                      Row(
                        children: [
                          Expanded(
                            child: OutlinedButton(
                              onPressed: () async {
                                await notifier.setFilters(
                                  vocal: VocalFilter.any,
                                  language: LanguageFilter.any,
                                  familiarity: Familiarity.balance,
                                );
                                setSheetState(() {});
                              },
                              child: const Text('��������'),
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: FilledButton(
                              onPressed: () => Navigator.pop(context),
                              child: const Text('���������'),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
            );
          },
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
    final t = progress * math.pi * 2;
    final pulse = playing ? 1.0 + 0.06 * math.sin(t * 2) : 1.0;

    // Glowing halo.
    final haloPaint = Paint()
      ..shader = RadialGradient(
        colors: [
          color.withValues(alpha: 0.35),
          color.withValues(alpha: 0.12),
          const Color(0x00000000),
        ],
      ).createShader(Rect.fromCircle(center: center, radius: radius));
    canvas.drawCircle(center, radius * pulse, haloPaint);

    // Tilted accretion disk.
    canvas.save();
    canvas.translate(center.dx, center.dy);
    canvas.rotate(0.45);
    canvas.scale(1.0, 0.38);
    for (var i = 0; i < 4; i++) {
      final r = radius * (0.55 + i * 0.1);
      final start = t + i * 0.9;
      final paint = Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 3
        ..color = color.withValues(alpha: 0.75 - i * 0.15)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 6);
      canvas.drawArc(
        Rect.fromCircle(center: Offset.zero, radius: r),
        start,
        math.pi * 1.35,
        false,
        paint,
      );
    }
    canvas.restore();

    // Orbital particles.
    final particlePaint = Paint()..color = color.withValues(alpha: 0.9);
    for (var i = 0; i < 12; i++) {
      final angle = t * 0.6 + i * math.pi / 6;
      final r = radius * (0.7 + 0.15 * math.sin(t + i));
      final pos = Offset(
        center.dx + r * math.cos(angle),
        center.dy + r * math.sin(angle) * 0.4,
      );
      canvas.drawCircle(pos, 2.0, particlePaint);
    }

    // Deep black core.
    final corePaint = Paint()..color = const Color(0xFF000000);
    canvas.drawCircle(center, radius * 0.22 * pulse, corePaint);
    final rimPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2
      ..color = color.withValues(alpha: 0.9);
    canvas.drawCircle(center, radius * 0.22 * pulse, rimPaint);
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

class _FilterGroup extends StatelessWidget {
  const _FilterGroup({required this.title, required this.children});

  final String title;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(title, style: Theme.of(context).textTheme.labelLarge),
        const SizedBox(height: 8),
        Wrap(spacing: 8, runSpacing: 8, children: children),
      ],
    );
  }
}

class _NeonChip extends StatelessWidget {
  const _NeonChip({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 200),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        decoration: BoxDecoration(
          color: selected
              ? const Color(0xFF7C4DFF).withValues(alpha: 0.2)
              : const Color(0xFF141A2A),
          borderRadius: BorderRadius.circular(20),
          border: Border.all(
            color: selected
                ? const Color(0xFF7C4DFF)
                : const Color(0xFF7C4DFF).withValues(alpha: 0.4),
            width: selected ? 2 : 1,
          ),
        ),
        child: Text(
          label,
          style: TextStyle(
            color: selected ? const Color(0xFF7C4DFF) : const Color(0xB3FFFFFF),
            fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
          ),
        ),
      ),
    );
  }
}
