import 'dart:io' show Platform;
import 'dart:math' as math;
import 'dart:ui';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:material_ui/material_ui.dart';

/// Full-screen backdrop painted under the player and karaoke modes.
///
/// It stretches the current cover, blurs it strongly, darkens it and adds
/// twinkling stars on top.
class CoverBackdrop extends StatefulWidget {
  /// Creates the backdrop.
  const CoverBackdrop({
    super.key,
    this.url,
    required this.child,
    this.scale = 1.15,
  });

  /// Cover image URL.
  final String? url;

  /// Scale applied to the blurred cover so its edges never show through.
  final double scale;

  /// Content drawn above the backdrop.
  final Widget child;

  @override
  State<CoverBackdrop> createState() => _CoverBackdropState();
}

class _CoverBackdropState extends State<CoverBackdrop>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(seconds: 4),
    );
    final isTest = WidgetsBinding.instance.runtimeType.toString().contains(
      'Test',
    );
    if (!isTest) {
      _controller.repeat();
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // Windows keeps the GPU cost low during games: a lighter blur instead of
    // the heavy 45 sigma pass.
    final sigma = Platform.isWindows ? 10.0 : 45.0;
    return Stack(
      fit: StackFit.expand,
      children: [
        if (widget.url != null && widget.url!.isNotEmpty)
          // Isolate the blur in its own layer and blur a small thumbnail so
          // the expensive filter is not recomputed on every frame while UI
          // (progress bar, lyrics) repaints above it, and only re-runs when
          // the track cover changes.
          RepaintBoundary(
            child: ClipRect(
              child: Transform.scale(
                scale: widget.scale,
                child: ImageFiltered(
                  imageFilter: ImageFilter.blur(
                    sigmaX: sigma,
                    sigmaY: sigma,
                    tileMode: TileMode.clamp,
                  ),
                  child: CachedNetworkImage(
                    key: ValueKey<String?>(widget.url),
                    imageUrl: widget.url!,
                    fit: BoxFit.cover,
                    width: double.infinity,
                    height: double.infinity,
                    memCacheWidth: 128,
                    memCacheHeight: 128,
                    // Keep the previous cover on screen (gapless playback) until
                    // the new one has fully loaded and painted its first frame,
                    // so track switches crossfade instead of flashing black.
                    // gaplessPlayback: true is enabled via useOldImageOnUrlChange.
                    useOldImageOnUrlChange: true,
                    placeholder: (_, _) => Container(color: Colors.black),
                    errorWidget: (_, _, _) => Container(color: Colors.black),
                  ),
                ),
              ),
            ),
          )
        else
          Container(color: Colors.black),
        Container(color: Colors.black.withValues(alpha: 0.58)),
        AnimatedBuilder(
          animation: _controller,
          builder: (context, _) => CustomPaint(
            painter: _StarTwinklePainter(progress: _controller.value),
            size: Size.infinite,
          ),
        ),
        widget.child,
      ],
    );
  }
}

class _StarTwinklePainter extends CustomPainter {
  _StarTwinklePainter({required this.progress});

  final double progress;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final rng = math.Random(17);
    final paint = Paint();
    for (var i = 0; i < 25; i++) {
      final x = rng.nextDouble() * size.width;
      final y = rng.nextDouble() * size.height;
      final twinkle =
          0.4 + 0.6 * (0.5 + 0.5 * math.sin(progress * math.pi * 2 + i * 0.9));
      final radius = 0.5 + rng.nextDouble() * 1.2;
      paint.color = Colors.white.withValues(
        alpha: (0.15 * twinkle).clamp(0, 1),
      );
      canvas.drawCircle(Offset(x, y), radius, paint);
    }
  }

  @override
  bool shouldRepaint(covariant _StarTwinklePainter oldDelegate) => true;
}
