import 'dart:math' as math;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:spacesound/core/i18n/generated/app_localizations.dart';
import 'package:spacesound/features/my_space/domain/match_score.dart';
import 'package:spacesound/core/providers/db_providers.dart';
import 'package:spacesound/core/providers/settings_providers.dart';
import 'package:spacesound/features/my_space/presentation/my_space_controller.dart';
import 'package:spacesound/features/onboarding/presentation/onboarding_screen.dart';
import 'package:spacesound/features/player/playback_controller.dart';
import 'package:spacesound/shared/motion/spring_motion.dart';
import 'package:spacesound/shared/widgets/cover_art.dart';
import 'package:spacesound/shared/widgets/screen_body.dart';

/// Start tab: endless recommendation queue with a mood switch (spec 8.3).
class MySpaceScreen extends ConsumerStatefulWidget {
  /// Creates the My Space tab.
  const MySpaceScreen({super.key});

  @override
  ConsumerState<MySpaceScreen> createState() => _MySpaceScreenState();
}

class _MySpaceScreenState extends ConsumerState<MySpaceScreen>
    with TickerProviderStateMixin {
  late final AnimationController _rotation;
  late final AnimationController _breath;
  late final Listenable _cosmos;
  late final List<_Star> _stars = _createStars();

  @override
  void initState() {
    super.initState();
    // Slow orbit: no visible jump when the loop restarts.
    _rotation = AnimationController(
      vsync: this,
      duration: const Duration(seconds: 8),
    );
    // Soft breathing of the event horizon, 2 s in and 2 s out.
    _breath = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 2000),
    );
    _cosmos = Listenable.merge([_rotation, _breath]);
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
    _breath.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // Activates the queue watcher that keeps 5 wave tracks ready.
    ref.watch(waveAutoRefillProvider);
    final l10n = AppLocalizations.of(context);
    final settings = ref.watch(settingsProvider);
    final likes = ref.watch(likesProvider);
    if (!likes.hasValue) {
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
    }
    if (!settings.onboardingDone && (likes.value?.isEmpty ?? true)) {
      return const OnboardingScreen();
    }
    final state = ref.watch(mySpaceProvider);
    final playing = ref.watch(playbackProvider.select((s) => s.playing));
    final current = ref.watch(playbackProvider.select((s) => s.current));

    if (playing) {
      if (!_rotation.isAnimating) _rotation.repeat();
      if (!_breath.isAnimating) _breath.repeat(reverse: true);
    } else {
      // Keep the current angle: stopping must not jump the ring.
      _rotation.stop();
      _breath.stop();
    }

    final notifier = ref.read(mySpaceProvider.notifier);
    final playback = ref.read(playbackProvider.notifier);
    final canvasSize = MediaQuery.sizeOf(context).width >= 600 ? 340.0 : 290.0;
    final accent = _accentColor(state.mood);
    final trackLabel = playing && current != null
        ? '${current.title} — ${current.artist}'
        : l10n.mySpaceLaunch;
    final hasCurrent = current != null;

    return Stack(
      children: [
        AnimatedBuilder(
          animation: _rotation,
          builder: (context, _) => Positioned.fill(
            child: CustomPaint(
              painter: _StarfieldPainter(
                progress: _rotation.value,
                stars: _stars,
              ),
            ),
          ),
        ),
        ScreenBody(
          title: l10n.navMySpace,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  SpringTap(
                    scale: 0.88,
                    child: IconButton(
                      tooltip: l10n.mySpaceTune,
                      icon: const Icon(Icons.tune),
                      onPressed: () =>
                          _openTuneSheet(context, state, notifier, l10n),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Expanded(
                child: Center(
                  child: AnimatedBuilder(
                    animation: _cosmos,
                    builder: (context, _) {
                      return SizedBox(
                        width: canvasSize,
                        height: canvasSize,
                        child: Stack(
                          alignment: Alignment.center,
                          children: [
                            CustomPaint(
                              size: Size(canvasSize, canvasSize),
                              painter: _CosmicPainter(
                                progress: _rotation.value,
                                breath: _breath.value,
                                playing: playing,
                                mood: state.mood,
                              ),
                            ),
                            Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                _OrbitButton(
                                  icon: Icons.skip_previous_rounded,
                                  tooltip: l10n.playerPrevious,
                                  accent: accent,
                                  onPressed: hasCurrent
                                      ? playback.previous
                                      : null,
                                ),
                                SizedBox(width: canvasSize * 0.16),
                                _HolePlayButton(
                                  playing: playing,
                                  accent: accent,
                                  onPressed: () {
                                    if (state.tracks.isEmpty) {
                                      notifier.loadMore();
                                      return;
                                    }
                                    final snapshot = ref.read(playbackProvider);
                                    if (snapshot.wave &&
                                        snapshot.current != null) {
                                      playback.togglePlay();
                                    } else {
                                      playback.playAll(
                                        state.tracks,
                                        index: 0,
                                        wave: true,
                                      );
                                    }
                                  },
                                ),
                                SizedBox(width: canvasSize * 0.16),
                                _OrbitButton(
                                  icon: Icons.skip_next_rounded,
                                  tooltip: l10n.playerNext,
                                  accent: accent,
                                  onPressed: hasCurrent ? playback.next : null,
                                ),
                              ],
                            ),
                          ],
                        ),
                      );
                    },
                  ),
                ),
              ),
              const SizedBox(height: 12),
              AnimatedSwitcher(
                duration: Motion.base,
                switchInCurve: Motion.settle,
                switchOutCurve: Motion.settle,
                child: Text(
                  trackLabel,
                  key: ValueKey(trackLabel),
                  textAlign: TextAlign.center,
                  style: Theme.of(context).textTheme.titleMedium
                      ?.copyWith(color: accent, fontWeight: FontWeight.w600),
                ),
              ),
              const SizedBox(height: 18),
              if (state.tracks.isEmpty)
                Text(l10n.mySpaceEmptyTitle, textAlign: TextAlign.center),
              FilledButton.tonal(
                onPressed: () => _openQueueSheet(context, state, l10n),
                child: Text(l10n.mySpaceQueue),
              ),
            ],
          ),
        ),
      ],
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
      showDragHandle: true,
      sheetAnimationStyle: const AnimationStyle(
        duration: Motion.slow,
        reverseDuration: Motion.base,
        curve: Motion.spring,
        reverseCurve: Motion.settle,
      ),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (context) {
        // A Consumer rebuilds the open sheet, so a chip repaints at once.
        return Consumer(
          builder: (context, sheetRef, _) {
            final current = sheetRef.watch(mySpaceProvider);
            return SafeArea(
              child: Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 540),
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: SingleChildScrollView(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Expanded(
                                child: Text(
                                  l10n.mySpaceTune,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: Theme.of(context).textTheme.titleLarge,
                                ),
                              ),
                              // Always in the tree: no conditional swap can
                              // race the animation and hide the button while
                              // filters are active.
                              Visibility(
                                visible: current.hasActiveFilters,
                                maintainSize: true,
                                maintainAnimation: true,
                                maintainState: true,
                                child: TextButton(
                                  key: const ValueKey('my_space_reset_button'),
                                  onPressed: current.hasActiveFilters
                                      ? () => notifier.setFilters(
                                          mood: Mood.any,
                                          vocal: VocalFilter.any,
                                          language: LanguageFilter.any,
                                          familiarity: Familiarity.balance,
                                        )
                                      : null,
                                  child: Text(l10n.mySpaceReset),
                                ),
                              ),
                              IconButton(
                                icon: const Icon(Icons.close_rounded),
                                onPressed: () => Navigator.pop(context),
                              ),
                            ],
                          ),
                          const SizedBox(height: 16),
                          _FilterGroup(
                            title: l10n.mySpaceFilterMood,
                            children: Mood.values.map((m) {
                              final label = switch (m) {
                                Mood.any => l10n.moodAny,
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
                                onTap: () => notifier.setMood(m),
                              );
                            }).toList(),
                          ),
                          const SizedBox(height: 12),
                          _FilterGroup(
                            title: l10n.mySpaceFilterCharacter,
                            children: VocalFilter.values.map((v) {
                              final label = switch (v) {
                                VocalFilter.any => l10n.mySpaceAny,
                                VocalFilter.vocal => l10n.mySpaceVocal,
                                VocalFilter.remix => l10n.mySpaceRemix,
                              };
                              return _NeonChip(
                                label: label,
                                selected: current.vocal == v,
                                onTap: () => notifier.setFilters(vocal: v),
                              );
                            }).toList(),
                          ),
                          const SizedBox(height: 12),
                          _FilterGroup(
                            title: l10n.mySpaceFilterLanguage,
                            children: LanguageFilter.values.map((v) {
                              final label = switch (v) {
                                LanguageFilter.any => l10n.mySpaceAny,
                                LanguageFilter.ru => l10n.mySpaceRu,
                                LanguageFilter.foreign => l10n.mySpaceForeign,
                              };
                              return _NeonChip(
                                label: label,
                                selected: current.language == v,
                                onTap: () => notifier.setFilters(language: v),
                              );
                            }).toList(),
                          ),
                          const SizedBox(height: 12),
                          _FilterGroup(
                            title: l10n.mySpaceFilterFamiliarity,
                            children: Familiarity.values.map((v) {
                              final label = switch (v) {
                                Familiarity.favorites => l10n.mySpaceFavorites,
                                Familiarity.balance => l10n.mySpaceBalance,
                                Familiarity.discover => l10n.mySpaceDiscover,
                              };
                              return _NeonChip(
                                label: label,
                                selected: current.familiarity == v,
                                onTap: () =>
                                    notifier.setFilters(familiarity: v),
                              );
                            }).toList(),
                          ),
                          const SizedBox(height: 12),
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
  }

  void _openQueueSheet(
    BuildContext context,
    MySpaceState state,
    AppLocalizations l10n,
  ) {
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      sheetAnimationStyle: const AnimationStyle(
        duration: Motion.slow,
        reverseDuration: Motion.base,
        curve: Motion.spring,
        reverseCurve: Motion.settle,
      ),
      builder: (context) {
        final wide = MediaQuery.sizeOf(context).width > 800;
        return ListView.builder(
          itemCount: state.tracks.length,
          itemBuilder: (context, index) {
            final track = state.tracks[index];
            return SpringTap(
              child: ListTile(
                contentPadding: EdgeInsets.symmetric(
                  horizontal: wide ? 20 : 16,
                  vertical: wide ? 6 : 0,
                ),
                leading: CoverArt(
                  url: track.artworkUrl,
                  size: wide ? 56 : 40,
                  radius: 10,
                ),
                title: Text(
                  track.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: wide ? Theme.of(context).textTheme.titleMedium : null,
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
              ),
            );
          },
        );
      },
    );
  }
}

Color _accentColor(Mood mood) {
  switch (mood) {
    case Mood.any:
      return const Color(0xFF8AB4F8);
    case Mood.calm:
    case Mood.focus:
      return const Color(0xFF00E5FF);
    case Mood.energy:
    case Mood.drive:
      return const Color(0xFFFFB300);
    case Mood.sad:
    case Mood.night:
      return const Color(0xFFB388FF);
  }
}

/// One background star. Positions are computed once, never per frame.
final class _Star {
  const _Star({
    required this.x,
    required this.y,
    required this.radius,
    required this.base,
    required this.phase,
    required this.color,
  });

  final double x;
  final double y;
  final double radius;
  final double base;
  final double phase;
  final Color color;
}

List<_Star> _createStars() {
  final rng = math.Random(42);
  return List<_Star>.generate(170, (i) {
    final choice = rng.nextInt(3);
    return _Star(
      x: rng.nextDouble(),
      y: rng.nextDouble(),
      base: 0.25 + rng.nextDouble() * 0.75,
      phase: i * 0.73,
      radius: 0.4 + rng.nextDouble() * 1.3,
      color: switch (choice) {
        0 => const Color(0xFFFFFFFF),
        1 => const Color(0xFF90CAF9),
        _ => const Color(0xFFFFE082),
      },
    );
  });
}

class _StarfieldPainter extends CustomPainter {
  _StarfieldPainter({required this.progress, required this.stars});

  final double progress;
  final List<_Star> stars;

  @override
  void paint(Canvas canvas, Size size) {
    final background = Paint()
      ..shader = const RadialGradient(
        center: Alignment.center,
        radius: 1.0,
        colors: [Color(0xFF050816), Color(0xFF000000)],
      ).createShader(Offset.zero & size);
    canvas.drawRect(Offset.zero & size, background);

    final starPaint = Paint();
    for (final star in stars) {
      final twinkle =
          0.55 + 0.45 * math.sin(progress * math.pi * 2 + star.phase);
      starPaint.color = star.color.withValues(
        alpha: (star.base * twinkle).clamp(0.0, 1.0),
      );
      canvas.drawCircle(
        Offset(star.x * size.width, star.y * size.height),
        star.radius,
        starPaint,
      );
    }
  }

  @override
  bool shouldRepaint(covariant _StarfieldPainter oldDelegate) =>
      oldDelegate.progress != progress;
}

class _CosmicPainter extends CustomPainter {
  _CosmicPainter({
    required this.progress,
    required this.breath,
    required this.playing,
    required this.mood,
  });

  final double progress;

  /// 0 to 1, eased breath of the event horizon.
  final double breath;
  final bool playing;
  final Mood mood;

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final radius = size.shortestSide / 2;
    final (primary, secondary) = _palette(mood);
    final t = progress * math.pi * 2;
    final eased = Motion.breath.transform(breath.clamp(0.0, 1.0));
    final horizon = playing ? 1.0 + 0.06 * eased : 1.0;

    // Einstein-ring arcs: two wide glow passes, then a bright core line.
    for (var i = 0; i < 3; i++) {
      final arcRadius = radius * (0.52 + i * 0.13);
      final tint = i == 0 ? primary : secondary;
      final rect = Rect.fromCircle(center: center, radius: arcRadius);
      final start = t * (i.isEven ? 1.0 : -1.0) + i * 1.1;
      final outerGlow = Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 16
        ..color = tint.withValues(alpha: 0.13)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 30);
      final innerGlow = Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 7
        ..color = tint.withValues(alpha: 0.34)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 14);
      final core = Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.6
        ..color = tint.withValues(alpha: 1.0)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 4);
      canvas.drawArc(rect, start, math.pi * 1.5, false, outerGlow);
      canvas.drawArc(rect, start, math.pi * 1.5, false, innerGlow);
      canvas.drawArc(rect, start, math.pi * 1.5, false, core);
    }

    // Tilted accretion-disk threads.
    canvas.save();
    canvas.translate(center.dx, center.dy);
    canvas.rotate(0.42);
    canvas.scale(1.0, 0.38);

    final rng = math.Random(7);
    for (var i = 0; i < 16; i++) {
      final threadRadius = radius * (0.44 + i * 0.034);
      final speed = 1 + (i % 3);
      final start = t * speed + i * 0.55;
      final sweep = math.pi * (1.05 + rng.nextDouble() * 0.9);
      final paint = Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.8
        ..shader =
            SweepGradient(
              colors: [
                primary.withValues(alpha: 0.0),
                primary.withValues(alpha: 0.95),
                Colors.white.withValues(alpha: 0.95),
                secondary.withValues(alpha: 1.0),
                primary.withValues(alpha: 0.8),
                primary.withValues(alpha: 0.0),
              ],
            ).createShader(
              Rect.fromCircle(center: Offset.zero, radius: threadRadius),
            )
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 4);
      canvas.drawArc(
        Rect.fromCircle(center: Offset.zero, radius: threadRadius),
        start,
        sweep,
        false,
        paint,
      );

      // Bright flare on each orbit.
      final flareAngle = start + sweep * 0.62;
      final flarePaint = Paint()
        ..color = (i.isEven ? primary : secondary).withValues(alpha: 0.95)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 6);
      canvas.drawCircle(
        Offset(
          threadRadius * math.cos(flareAngle),
          threadRadius * math.sin(flareAngle),
        ),
        3.2,
        flarePaint,
      );
    }
    canvas.restore();

    // Glowing micro-particles around the disk.
    final particlePaint = Paint();
    final particleRng = math.Random(99);
    for (var i = 0; i < 46; i++) {
      final angle = t + i * math.pi / 23 + particleRng.nextDouble();
      final distance = radius * (0.5 + particleRng.nextDouble() * 0.42);
      final x = center.dx + distance * math.cos(angle);
      final y = center.dy + distance * math.sin(angle) * 0.42;
      final alpha = 0.25 + 0.75 * (0.5 + 0.5 * math.sin(t + i));
      particlePaint.color = (i.isEven ? primary : secondary).withValues(
        alpha: alpha.clamp(0.0, 1.0),
      );
      canvas.drawCircle(Offset(x, y), 1.3, particlePaint);
    }

    // Deep black event horizon with a soft photon ring.
    final coreRadius = radius * 0.15 * horizon;
    final halo = Paint()
      ..shader = RadialGradient(
        colors: [
          primary.withValues(alpha: 0.30),
          primary.withValues(alpha: 0.0),
        ],
      ).createShader(Rect.fromCircle(center: center, radius: coreRadius * 2.2));
    canvas.drawCircle(center, coreRadius * 2.2, halo);
    final corePaint = Paint()
      ..shader = const RadialGradient(
        colors: [Color(0xFF000000), Color(0xFF01030A)],
      ).createShader(Rect.fromCircle(center: center, radius: coreRadius));
    canvas.drawCircle(center, coreRadius, corePaint);

    final rimPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.0
      ..color = primary.withValues(alpha: 0.95)
      ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 6);
    canvas.drawCircle(center, coreRadius, rimPaint);
    final thinRim = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 0.9
      ..color = Colors.white.withValues(alpha: 0.55);
    canvas.drawCircle(center, coreRadius * 1.04, thinRim);
  }

  (Color, Color) _palette(Mood mood) {
    switch (mood) {
      case Mood.any:
        return (const Color(0xFF8AB4F8), const Color(0xFF5C6BC0));
      case Mood.calm:
      case Mood.focus:
        return (const Color(0xFF00E5FF), const Color(0xFF26C6DA));
      case Mood.energy:
      case Mood.drive:
        return (const Color(0xFFFFB300), const Color(0xFFFF6D00));
      case Mood.sad:
      case Mood.night:
        return (const Color(0xFFB388FF), const Color(0xFFB0BEC5));
    }
  }

  @override
  bool shouldRepaint(covariant _CosmicPainter oldDelegate) => true;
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

/// Small translucent orbit button next to the black hole.
class _OrbitButton extends StatelessWidget {
  const _OrbitButton({
    required this.icon,
    required this.tooltip,
    required this.accent,
    required this.onPressed,
  });

  final IconData icon;
  final String tooltip;
  final Color accent;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    final enabled = onPressed != null;
    return SpringTap(
      scale: 0.9,
      child: Tooltip(
        message: tooltip,
        child: Container(
          width: 46,
          height: 46,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: const Color(0x14FFFFFF),
            border: Border.all(
              color: accent.withValues(alpha: enabled ? 0.45 : 0.12),
            ),
            boxShadow: enabled
                ? [
                    BoxShadow(
                      color: accent.withValues(alpha: 0.26),
                      blurRadius: 18,
                      spreadRadius: 1,
                    ),
                  ]
                : null,
          ),
          child: IconButton(
            padding: EdgeInsets.zero,
            iconSize: 24,
            color: enabled ? const Color(0xF2FFFFFF) : const Color(0x4DFFFFFF),
            onPressed: onPressed,
            icon: Icon(icon),
          ),
        ),
      ),
    );
  }
}

/// Large translucent play/pause button in the middle of the black hole.
class _HolePlayButton extends StatelessWidget {
  const _HolePlayButton({
    required this.playing,
    required this.accent,
    required this.onPressed,
  });

  final bool playing;
  final Color accent;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    return SpringTap(
      scale: 0.92,
      onTap: onPressed,
      child: Semantics(
        button: true,
        label: playing ? 'Pause' : 'Play',
        child: Container(
          width: 84,
          height: 84,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            gradient: const RadialGradient(
              colors: [Color(0x40000000), Color(0xE6000000)],
            ),
            border: Border.all(
              color: accent.withValues(alpha: 0.55),
              width: 1.4,
            ),
            boxShadow: [
              BoxShadow(
                color: accent.withValues(alpha: 0.35),
                blurRadius: 28,
                spreadRadius: 3,
              ),
            ],
          ),
          child: AnimatedSwitcher(
            duration: Motion.base,
            switchInCurve: Motion.spring,
            switchOutCurve: Motion.settle,
            transitionBuilder: (child, animation) =>
                ScaleTransition(scale: animation, child: child),
            child: Icon(
              playing ? Icons.pause_rounded : Icons.play_arrow_rounded,
              key: ValueKey(playing),
              size: 44,
              color: accent,
              shadows: [
                Shadow(color: accent.withValues(alpha: 0.9), blurRadius: 18),
              ],
            ),
          ),
        ),
      ),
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
    return SpringTap(
      scale: 0.94,
      onTap: onTap,
      child: AnimatedContainer(
        duration: Motion.base,
        curve: Motion.spring,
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
