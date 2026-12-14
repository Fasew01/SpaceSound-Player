import 'package:material_ui/material_ui.dart';

/// Shared motion language (Yandex Music style spring physics).
///
/// One place for timings and curves, so every interaction feels the same.
abstract final class Motion {
  /// Hover and tiny state changes.
  static const Duration quick = Duration(milliseconds: 220);

  /// Standard enter/exit and press release.
  static const Duration base = Duration(milliseconds: 320);

  /// Sheets, tab switches and the mini player.
  static const Duration slow = Duration(milliseconds: 450);

  /// Overshoot curve for a spring feel.
  static const Curve spring = Curves.easeOutBack;

  /// Smooth symmetric motion for position and opacity.
  static const Curve smooth = Curves.easeInOutCubic;

  /// Fast start, soft landing.
  static const Curve settle = Curves.easeOutCubic;

  /// Breathing motion of the My Space ring.
  static const Curve breath = Curves.easeInOutSine;
}

/// Scales its child down while a pointer is pressed, then springs back.
///
/// It uses [Listener], not [GestureDetector], so taps still reach the child.
class SpringPressable extends StatefulWidget {
  /// Wraps [child]; [onTap] is optional and fires after a full press.
  const SpringPressable({
    super.key,
    required this.child,
    this.onTap,
    this.pressedScale = 0.95,
    this.duration = Motion.base,
  });

  /// Content that gets the spring scale.
  final Widget child;

  /// Called when the pointer lifts inside the widget.
  final VoidCallback? onTap;

  /// Scale while pressed; 1.0 means no shrink.
  final double pressedScale;

  /// Length of the scale animation.
  final Duration duration;

  @override
  State<SpringPressable> createState() => _SpringPressableState();
}

class _SpringPressableState extends State<SpringPressable> {
  bool _pressed = false;

  void _setPressed(bool value) {
    if (_pressed == value) return;
    setState(() => _pressed = value);
  }

  @override
  Widget build(BuildContext context) {
    return Listener(
      onPointerDown: (_) => _setPressed(true),
      onPointerUp: (_) => _setPressed(false),
      onPointerCancel: (_) => _setPressed(false),
      child: GestureDetector(
        behavior: HitTestBehavior.deferToChild,
        onTap: widget.onTap,
        child: AnimatedScale(
          scale: _pressed ? widget.pressedScale : 1.0,
          duration: widget.duration,
          curve: Motion.spring,
          child: widget.child,
        ),
      ),
    );
  }
}

/// Spring scale for buttons: shrinks on tap without touching the tap handler.
class SpringTap extends StatelessWidget {
  /// Wraps [child] with [SpringPressable].
  const SpringTap({
    super.key,
    required this.child,
    this.onTap,
    this.scale = 0.92,
  });

  /// Button or icon that receives the spring.
  final Widget child;

  /// Optional tap callback; leave null when the child handles the tap.
  final VoidCallback? onTap;

  /// Scale while pressed.
  final double scale;

  @override
  Widget build(BuildContext context) =>
      SpringPressable(onTap: onTap, pressedScale: scale, child: child);
}
