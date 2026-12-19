import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

/// Single-line text that stays centered while it fits and scrolls smoothly
/// back and forth only when it is actually wider than the available space.
class MarqueeText extends StatelessWidget {
  /// Creates the marquee.
  const MarqueeText(
    this.text, {
    super.key,
    this.style,
    this.textAlign = TextAlign.center,
    this.gap = 48,
    this.velocity = 42,
  });

  /// Text to show.
  final String text;

  /// Text style.
  final TextStyle? style;

  /// Alignment when the text fits.
  final TextAlign textAlign;

  /// Trailing gap between the end and the start while scrolling.
  final double gap;

  /// Scroll speed in logical pixels per second.
  final double velocity;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final scaler =
            MediaQuery.maybeTextScalerOf(context) ?? TextScaler.noScaling;
        final direction = Directionality.of(context);
        final painter = TextPainter(
          text: TextSpan(text: text, style: style),
          maxLines: 1,
          textDirection: direction,
          textScaler: scaler,
        )..layout();
        final textWidth = painter.width;
        final height = painter.height;
        painter.dispose();
        final maxWidth = constraints.maxWidth;
        if (textWidth <= maxWidth + 0.5) {
          return Text(
            text,
            style: style,
            maxLines: 1,
            softWrap: false,
            overflow: TextOverflow.visible,
            textAlign: textAlign,
          );
        }
        return RepaintBoundary(
          child: SizedBox(
            height: height,
            width: maxWidth,
            child: _MarqueeScroller(
              text: text,
              style: style,
              distance: textWidth - maxWidth + gap,
              velocity: velocity,
            ),
          ),
        );
      },
    );
  }
}

class _MarqueeScroller extends StatefulWidget {
  const _MarqueeScroller({
    required this.text,
    required this.style,
    required this.distance,
    required this.velocity,
  });

  final String text;
  final TextStyle? style;
  final double distance;
  final double velocity;

  @override
  State<_MarqueeScroller> createState() => _MarqueeScrollerState();
}

class _MarqueeScrollerState extends State<_MarqueeScroller>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: _durationFor(widget.distance),
  )..repeat(reverse: true);

  Duration _durationFor(double distance) {
    final ms = math.max(
      1400,
      (distance / math.max(1, widget.velocity) * 1000).round(),
    );
    return Duration(milliseconds: ms);
  }

  @override
  void didUpdateWidget(covariant _MarqueeScroller oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.distance != widget.distance ||
        oldWidget.velocity != widget.velocity) {
      _controller.duration = _durationFor(widget.distance);
      if (!_controller.isAnimating) {
        _controller.repeat(reverse: true);
      }
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ClipRect(
      child: AnimatedBuilder(
        animation: _controller,
        builder: (context, child) {
          return Transform.translate(
            offset: Offset(-_controller.value * widget.distance, 0),
            child: child,
          );
        },
        child: OverflowBox(
          alignment: Alignment.centerLeft,
          maxWidth: double.infinity,
          child: Text(
            widget.text,
            style: widget.style,
            maxLines: 1,
            softWrap: false,
            overflow: TextOverflow.visible,
          ),
        ),
      ),
    );
  }
}
