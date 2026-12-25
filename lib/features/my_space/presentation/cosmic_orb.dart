import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';
import 'package:spacesound/features/my_space/domain/match_score.dart';
import 'package:spacesound/shared/motion/spring_motion.dart';

/// A black-hole stage used at the centre of My Space.
///
/// The event horizon is a deep near-black disc with a thin photon ring. A
/// tilted accretion disk in purple, indigo and neon cyan wraps around it, with
/// luminous orbital rings and sparkling particles. Everything is driven by
/// [time] (continuous seconds), so the screen owns one smooth ticker and the
/// orb stays a cheap stateless paint layer.
class CosmicOrb extends StatefulWidget {
  /// Creates the orb.
  const CosmicOrb({
    super.key,
    required this.size,
    required this.time,
    required this.playing,
    required this.mood,
    this.starting = false,
    this.onTap,
    this.showPlayAlways = false,
  });

  /// Side length of the square stage.
  final double size;

  /// Continuous animation time in seconds.
  final double time;

  /// Whether the wave is playing.
  final bool playing;

  /// Mood that subtly tints the outer sparks.
  final Mood mood;

  /// `true` while the first wave tracks are loading and starting.
  final bool starting;

  /// Tapping the sphere starts or pauses the wave.
  final VoidCallback? onTap;

  /// Keeps the center play badge visible on touch devices until playback
  /// starts; once playing it fades out smoothly.
  final bool showPlayAlways;

  @override
  State<CosmicOrb> createState() => _CosmicOrbState();
}

class _CosmicOrbState extends State<CosmicOrb> {
  bool _hovering = false;

  @override
  Widget build(BuildContext context) {
    final showOverlay =
        widget.onTap != null &&
        (widget.starting ||
            _hovering ||
            (widget.showPlayAlways && !widget.playing));
    // The stage is intentionally transparent: the single starfield behind
    // My Space stays visible through every corner around the black hole.
    return SizedBox.square(
      dimension: widget.size,
      child: Stack(
        alignment: Alignment.center,
        clipBehavior: Clip.none,
        children: [
          CustomPaint(
            size: Size.square(widget.size),
            painter: _BlackHolePainter(
              time: widget.time,
              playing: widget.playing,
              mood: widget.mood,
              hovering: _hovering,
            ),
          ),
          Positioned.fill(
            child: Semantics(
              button: widget.onTap != null,
              label: widget.starting
                  ? 'Loading'
                  : (widget.playing ? 'Pause' : 'Play'),
              child: MouseRegion(
                cursor: widget.onTap == null
                    ? SystemMouseCursors.basic
                    : SystemMouseCursors.click,
                onEnter: (_) => setState(() => _hovering = true),
                onExit: (_) => setState(() => _hovering = false),
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: widget.onTap,
                  child: Center(
                    child: AnimatedOpacity(
                      opacity: showOverlay ? 1 : 0,
                      duration: Motion.quick,
                      curve: Motion.settle,
                      child: AnimatedScale(
                        scale: showOverlay ? 1 : 0.86,
                        duration: Motion.quick,
                        curve: Motion.spring,
                        child: Container(
                          key: const ValueKey('orb_play_overlay'),
                          width: widget.size * 0.17,
                          height: widget.size * 0.17,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: Colors.black.withValues(alpha: 0.5),
                            border: Border.all(
                              color: Colors.white.withValues(alpha: 0.55),
                              width: 1.2,
                            ),
                            boxShadow: [
                              BoxShadow(
                                color: const Color(0xFF8B5CF6)
                                    .withValues(alpha: 0.38),
                                blurRadius: 24,
                                spreadRadius: 1,
                              ),
                            ],
                          ),
                          child: widget.starting
                              ? SizedBox(
                                  width: widget.size * 0.08,
                                  height: widget.size * 0.08,
                                  child: const CircularProgressIndicator(
                                    strokeWidth: 2,
                                    color: Colors.white,
                                  ),
                                )
                              : Icon(
                                  widget.playing
                                      ? Icons.pause_rounded
                                      : Icons.play_arrow_rounded,
                                  size: widget.size * 0.085,
                                  color: Colors.white,
                                ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _BlackHolePainter extends CustomPainter {
  /// Cached static sphere + atmosphere glow, keyed by size/mood/playing state.
  static final Map<String, ui.Picture> _staticCache = <String, ui.Picture>{};

  _BlackHolePainter({
    required this.time,
    required this.playing,
    required this.mood,
    required this.hovering,
  });

  final double time;
  final bool playing;
  final Mood mood;
  final bool hovering;

  static const _purple = Color(0xFF9B6BFF);
  static const _indigo = Color(0xFF6366F1);
  static const _cyan = Color(0xFF22D3EE);
  static const _magenta = Color(0xFFC084FC);
  static const _void = Color(0xFF040508);

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final center = size.center(Offset.zero);
    final radius = size.shortestSide / 2;
    final horizon = radius * 0.38;
    // One slow turn per 24 seconds. Every periodic term uses whole multiples
    // of this phase, and the clock never resets, so the motion stays seamless.
    final t = time * (math.pi * 2 / 24.0);
    final energy = playing ? 1.0 : 0.62;
    // The disk tilt is fixed: no high-frequency wobble on subpixel positions.
    const tilt = -0.3;
    final accent = _moodAccent(mood);

    // Pre-render the static sphere + atmosphere glow into a cached picture so
    // the heavy gradients are not redrawn on every frame.
    final staticKey =
        '${size.width.round()}x${size.height.round()}_${playing}_$mood';
    var staticPicture = _staticCache[staticKey];
    if (staticPicture == null) {
      final recorder = ui.PictureRecorder();
      final staticCanvas = Canvas(recorder);
      _drawStatic(staticCanvas, center, radius, horizon, energy, accent);
      staticPicture = recorder.endRecording();
      _staticCache[staticKey] = staticPicture;
    }
    canvas.drawPicture(staticPicture);

    _drawAccretionDisk(
      canvas,
      center,
      radius,
      horizon,
      t,
      tilt,
      energy,
      front: false,
    );
    _drawOrbitalRings(canvas, center, radius, horizon, t, energy, front: false);
    _drawHorizon(canvas, center, horizon, t, energy);
    _drawAccretionDisk(
      canvas,
      center,
      radius,
      horizon,
      t,
      tilt,
      energy,
      front: true,
    );
    _drawOrbitalRings(canvas, center, radius, horizon, t, energy, front: true);
    _drawParticles(canvas, center, radius, horizon, t, tilt, energy, accent);
    if (hovering) {
      canvas.drawCircle(
        center,
        horizon * 1.08,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.8
          ..color = Colors.white.withValues(alpha: 0.34)
          ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 8),
      );
    }
  }

  void _drawAmbient(
    Canvas canvas,
    Offset center,
    double radius,
    double t,
    double energy,
    Color accent,
  ) {
    canvas.drawCircle(
      center,
      radius * 1.02,
      Paint()
        ..shader = RadialGradient(
          colors: [
            _indigo.withValues(alpha: 0.24 * energy),
            _purple.withValues(alpha: 0.13 * energy),
            accent.withValues(alpha: 0.04 * energy),
            Colors.transparent,
          ],
          stops: const [0.0, 0.4, 0.72, 1.0],
        ).createShader(Rect.fromCircle(center: center, radius: radius * 1.02)),
    );
    final cyanCenter = Offset(
      center.dx + math.cos(t) * radius * 0.34,
      center.dy - radius * 0.28,
    );
    canvas.drawCircle(
      cyanCenter,
      radius * 0.58,
      Paint()
        ..shader =
            RadialGradient(
              colors: [
                _cyan.withValues(alpha: 0.2 * energy),
                Colors.transparent,
              ],
            ).createShader(
              Rect.fromCircle(center: cyanCenter, radius: radius * 0.58),
            )
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 16),
    );
  }

  void _drawStatic(
    Canvas canvas,
    Offset center,
    double radius,
    double horizon,
    double energy,
    Color accent,
  ) {
    // Atmosphere glow (static frame).
    _drawAmbient(canvas, center, radius, 0, energy, accent);
    final rect = Rect.fromCircle(center: center, radius: horizon);
    // Deep, near-black event horizon (static).
    canvas.drawCircle(
      center,
      horizon,
      Paint()
        ..shader = const RadialGradient(
          colors: [_void, _void, Color(0xFF08070F), Color(0xFF15102A)],
          stops: [0.0, 0.72, 0.92, 1.0],
        ).createShader(rect),
    );
    canvas.drawCircle(
      center,
      horizon,
      Paint()
        ..shader = RadialGradient(
          center: const Alignment(-0.3, -0.35),
          radius: 1.0,
          colors: [
            Colors.white.withValues(alpha: 0.05),
            Colors.transparent,
            Colors.black.withValues(alpha: 0.55),
          ],
          stops: const [0.0, 0.45, 1.0],
        ).createShader(rect),
    );
  }

  void _drawAccretionDisk(
    Canvas canvas,
    Offset center,
    double radius,
    double horizon,
    double t,
    double tilt,
    double energy, {
    required bool front,
  }) {
    canvas.save();
    canvas.translate(center.dx, center.dy);
    canvas.rotate(tilt);
    canvas.scale(1.0, 0.36);
    // Draw the far half behind the horizon and the near half in front of it.
    final clip = front
        ? Rect.fromLTWH(-radius * 1.1, 0, radius * 2.2, radius * 1.2)
        : Rect.fromLTWH(
            -radius * 1.1,
            -radius * 1.2,
            radius * 2.2,
            radius * 1.2,
          );
    canvas.clipRect(clip);

    // Soft luminous body of the disk.
    final bodyRadius = radius * 0.72;
    canvas.drawCircle(
      Offset.zero,
      bodyRadius,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = radius * 0.19
        ..shader = SweepGradient(
          colors: [
            Colors.transparent,
            _indigo.withValues(alpha: 0.26 * energy),
            _purple.withValues(alpha: 0.62 * energy),
            Colors.white.withValues(alpha: 0.48 * energy),
            _cyan.withValues(alpha: 0.56 * energy),
            _indigo.withValues(alpha: 0.2 * energy),
            Colors.transparent,
          ],
          transform: GradientRotation(t),
        ).createShader(Rect.fromCircle(center: Offset.zero, radius: bodyRadius))
        ..maskFilter = MaskFilter.blur(BlurStyle.normal, radius * 0.08),
    );

    // Fine tilted streams rotating at different speeds.
    for (var i = 0; i < 7; i++) {
      final ringRadius = radius * (0.46 + i * 0.065);
      final start = t * (i.isEven ? 1.0 : -1.0) + i * 0.83;
      final sweep = math.pi * (1.05 + (i % 3) * 0.26);
      final paint = Paint()
        ..style = PaintingStyle.stroke
        ..strokeCap = StrokeCap.round
        ..strokeWidth = radius * (0.016 + (i % 3) * 0.011)
        ..shader = SweepGradient(
          colors: [
            Colors.transparent,
            _indigo.withValues(alpha: 0.5 * energy),
            _purple.withValues(alpha: 0.92 * energy),
            Colors.white.withValues(alpha: 0.9 * energy),
            _cyan.withValues(alpha: 0.85 * energy),
            _magenta.withValues(alpha: 0.45 * energy),
            Colors.transparent,
          ],
          transform: GradientRotation(start),
        ).createShader(Rect.fromCircle(center: Offset.zero, radius: ringRadius))
        ..maskFilter = MaskFilter.blur(
          BlurStyle.normal,
          i.isEven ? radius * 0.018 : radius * 0.035,
        );
      canvas.drawArc(
        Rect.fromCircle(center: Offset.zero, radius: ringRadius),
        start,
        sweep,
        false,
        paint,
      );
    }

    // Bright inner edge near the photon sphere.
    final inner = horizon * 1.16;
    canvas.drawCircle(
      Offset.zero,
      inner,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = radius * 0.035
        ..shader = SweepGradient(
          colors: [
            _cyan.withValues(alpha: 0.15),
            _cyan.withValues(alpha: 0.8 * energy),
            Colors.white.withValues(alpha: 0.85 * energy),
            _purple.withValues(alpha: 0.85 * energy),
            _purple.withValues(alpha: 0.15),
          ],
          transform: GradientRotation(-t),
        ).createShader(Rect.fromCircle(center: Offset.zero, radius: inner))
        ..maskFilter = MaskFilter.blur(BlurStyle.normal, radius * 0.02),
    );

    // Breathing hot spot travelling along the disk.
    final hotAngle = t;
    final hotRadius = radius * 0.7;
    final hot = Offset(
      hotRadius * math.cos(hotAngle),
      hotRadius * math.sin(hotAngle),
    );
    final hotColor = Color.lerp(_purple, _cyan, 0.5 + 0.5 * math.sin(t))!;
    canvas.drawCircle(
      hot,
      radius * 0.045,
      Paint()
        ..color = hotColor.withValues(alpha: 0.55 * energy)
        ..maskFilter = MaskFilter.blur(BlurStyle.normal, radius * 0.07),
    );
    canvas.drawCircle(
      hot,
      radius * 0.016,
      Paint()..color = Colors.white.withValues(alpha: 0.85 * energy),
    );
    canvas.restore();
  }

  void _drawOrbitalRings(
    Canvas canvas,
    Offset center,
    double radius,
    double horizon,
    double t,
    double energy, {
    required bool front,
  }) {
    // A second pair of tilted rings gives the stage depth without a container.
    _ring(
      canvas,
      center,
      radius * 0.93,
      angle: 0.52,
      squash: 0.3,
      rotation: t + (front ? 0 : 2.4),
      sweep: math.pi * 0.92,
      width: front ? 1.7 : 1.2,
      opacity: (front ? 0.6 : 0.34) * energy,
      colorA: _cyan,
      colorB: _indigo,
      front: front,
    );
    _ring(
      canvas,
      center,
      radius * 0.84,
      angle: -0.78,
      squash: 0.52,
      rotation: -t + (front ? 3.7 : 0.9),
      sweep: math.pi * 0.72,
      width: front ? 1.4 : 1.0,
      opacity: (front ? 0.48 : 0.28) * energy,
      colorA: _purple,
      colorB: _magenta,
      front: front,
    );
  }

  void _ring(
    Canvas canvas,
    Offset center,
    double ringRadius, {
    required double angle,
    required double squash,
    required double rotation,
    required double sweep,
    required double width,
    required double opacity,
    required Color colorA,
    required Color colorB,
    required bool front,
  }) {
    canvas.save();
    canvas.translate(center.dx, center.dy);
    canvas.rotate(angle);
    canvas.scale(1.0, squash);
    final rect = Rect.fromCircle(center: Offset.zero, radius: ringRadius);
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = width
      ..strokeCap = StrokeCap.round
      ..shader = SweepGradient(
        colors: [
          Colors.transparent,
          colorA.withValues(alpha: opacity),
          Colors.white.withValues(alpha: (opacity * 1.1).clamp(0.0, 1.0)),
          colorB.withValues(alpha: opacity),
          Colors.transparent,
        ],
        transform: GradientRotation(rotation),
      ).createShader(rect)
      ..maskFilter = MaskFilter.blur(BlurStyle.normal, front ? 2.5 : 4.5);
    canvas.drawArc(rect, rotation, sweep, false, paint);

    if (front) {
      final beadAngle = rotation + sweep * 0.7;
      final bead = Offset(
        ringRadius * math.cos(beadAngle),
        ringRadius * math.sin(beadAngle),
      );
      canvas.drawCircle(
        bead,
        width * 1.5,
        Paint()
          ..color = Colors.white.withValues(
            alpha: (opacity * 1.5).clamp(0.0, 1.0),
          )
          ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 3),
      );
    }
    canvas.restore();
  }

  void _drawHorizon(
    Canvas canvas,
    Offset center,
    double horizon,
    double t,
    double energy,
  ) {
    final horizonRadius = horizon;
    final rect = Rect.fromCircle(center: center, radius: horizonRadius);

    // Outer lensing halo.
    canvas.drawCircle(
      center,
      horizonRadius * 1.16,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = horizonRadius * 0.16
        ..shader =
            SweepGradient(
              colors: [
                _indigo.withValues(alpha: 0.12),
                _purple.withValues(alpha: 0.55 * energy),
                Colors.white.withValues(alpha: 0.7 * energy),
                _cyan.withValues(alpha: 0.55 * energy),
                _indigo.withValues(alpha: 0.12),
              ],
              transform: GradientRotation(t),
            ).createShader(
              Rect.fromCircle(center: center, radius: horizonRadius * 1.24),
            )
        ..maskFilter = MaskFilter.blur(BlurStyle.normal, horizonRadius * 0.14),
    );

    // Photon ring: thin, bright and slightly asymmetric.
    canvas.drawCircle(
      center,
      horizonRadius * 1.01,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.2
        ..shader = SweepGradient(
          colors: [
            _purple.withValues(alpha: 0.65),
            Colors.white.withValues(alpha: 0.95 * energy),
            _cyan.withValues(alpha: 0.9 * energy),
            _indigo.withValues(alpha: 0.65),
            _purple.withValues(alpha: 0.65),
          ],
          transform: GradientRotation(t),
        ).createShader(rect)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 1.4),
    );
    canvas.drawArc(
      Rect.fromCircle(center: center, radius: horizonRadius * 1.015),
      -2.65,
      1.25,
      false,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.8
        ..strokeCap = StrokeCap.round
        ..color = Colors.white.withValues(alpha: 0.72 * energy)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 4.5),
    );
  }

  void _drawParticles(
    Canvas canvas,
    Offset center,
    double radius,
    double horizon,
    double t,
    double tilt,
    double energy,
    Color accent,
  ) {
    final paint = Paint();
    for (var i = 0; i < 74; i++) {
      final seed = (i * 0.754877666) % 1.0;
      final orbit = horizon * 1.28 + seed * radius * 0.58;
      // Whole turns per cycle keep the particle field seamless at the loop.
      final speed = 1 + (i % 4);
      final angle = i * 2.3999632297 + t * speed * (i.isEven ? 1 : -1);
      final inDisk = i % 3 != 0;
      double x;
      double y;
      if (inDisk) {
        final lx = orbit * math.cos(angle);
        final ly = orbit * math.sin(angle) * 0.36;
        x = lx * math.cos(tilt) - ly * math.sin(tilt);
        y = lx * math.sin(tilt) + ly * math.cos(tilt);
      } else {
        final flat = orbit * (0.72 + 0.28 * seed);
        x = flat * math.cos(angle);
        y = flat * math.sin(angle) * 0.86;
      }
      final twinkle = 0.45 + 0.55 * math.sin(t * 2.0 + i * 1.37).abs();
      final depth = (math.sin(angle) + 1) / 2;
      final dotRadius = (0.7 + depth * 1.5) * (0.85 + seed * 0.4);
      final alpha = ((0.22 + depth * 0.62) * twinkle * energy).clamp(0.0, 1.0);
      final color = switch (i % 6) {
        0 => Colors.white,
        1 || 2 => _purple,
        3 || 4 => _cyan,
        _ => accent,
      };
      final point = Offset(center.dx + x, center.dy + y);
      paint.color = color.withValues(alpha: alpha);
      canvas.drawCircle(point, dotRadius, paint);
      if (i % 11 == 0 && depth > 0.52) {
        // Occasional four-point sparkle.
        final glow = Paint()
          ..color = color.withValues(alpha: alpha * 0.34)
          ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 4);
        canvas.drawCircle(point, dotRadius * 2.8, glow);
        final ray = Paint()
          ..color = Colors.white.withValues(alpha: alpha * 0.8)
          ..strokeWidth = 0.9
          ..strokeCap = StrokeCap.round;
        final rayLength = dotRadius * 3.6;
        canvas.drawLine(
          Offset(point.dx - rayLength, point.dy),
          Offset(point.dx + rayLength, point.dy),
          ray,
        );
        canvas.drawLine(
          Offset(point.dx, point.dy - rayLength),
          Offset(point.dx, point.dy + rayLength),
          ray,
        );
      }
    }
  }

  Color _moodAccent(Mood mood) {
    switch (mood) {
      case Mood.any:
        return const Color(0xFF8AB4F8);
      case Mood.calm:
      case Mood.focus:
        return _cyan;
      case Mood.energy:
      case Mood.drive:
        return const Color(0xFFFFB300);
      case Mood.sad:
      case Mood.night:
        return _magenta;
      case Mood.sleep:
        return const Color(0xFF7C9CFF);
    }
  }

  @override
  bool shouldRepaint(covariant _BlackHolePainter oldDelegate) =>
      oldDelegate.time != time ||
      oldDelegate.playing != playing ||
      oldDelegate.mood != mood ||
      oldDelegate.hovering != hovering; // keep painter independent of UI overlay
}
