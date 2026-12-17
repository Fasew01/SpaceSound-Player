// ignore_for_file: deprecated_member_use

import 'package:material_ui/material_ui.dart';
import 'package:window_manager/legacy.dart';

/// Whether the app draws its own Windows title bar.
///
/// Set from `main()` on desktop. Widget tests and mobile builds keep the
/// system chrome, so their layouts and golden trees do not change.
abstract final class AppWindowChrome {
  /// Turns the custom title bar on.
  static bool enabled = false;
}

/// A thin, dark title bar that replaces the Windows caption.
///
/// The empty middle is a drag area; double-clicking it maximizes or restores
/// the window. The window buttons are readable at rest and light up on hover.
class WindowTitleBar extends StatefulWidget {
  /// Creates the title bar.
  const WindowTitleBar({super.key, this.height = 44});

  /// Height of the bar.
  final double height;

  @override
  State<WindowTitleBar> createState() => _WindowTitleBarState();
}

class _WindowTitleBarState extends State<WindowTitleBar> {
  bool _maximized = false;
  _TitleBarListener? _listener;

  @override
  void initState() {
    super.initState();
    _syncMaximized();
    final listener = _TitleBarListener(
      onMaximize: () => _setMaximized(true),
      onUnmaximize: () => _setMaximized(false),
    );
    _listener = listener;
    try {
      windowManager.addListener(listener);
    } catch (_) {
      // The native window may not exist yet; the buttons still work later.
    }
  }

  @override
  void dispose() {
    final listener = _listener;
    if (listener != null) {
      try {
        windowManager.removeListener(listener);
      } catch (_) {
        // Ignore teardown races.
      }
    }
    super.dispose();
  }

  Future<void> _syncMaximized() async {
    try {
      final value = await windowManager.isMaximized();
      if (mounted) _setMaximized(value);
    } catch (_) {
      // Keep the restore icon until the native window answers.
    }
  }

  void _setMaximized(bool value) {
    if (!mounted || _maximized == value) return;
    setState(() => _maximized = value);
  }

  Future<void> _toggleMaximize() async {
    try {
      if (await windowManager.isMaximized()) {
        await windowManager.unmaximize();
        _setMaximized(false);
      } else {
        await windowManager.maximize();
        _setMaximized(true);
      }
    } catch (_) {
      // A window that cannot be resized keeps its current size.
    }
  }

  Future<void> _minimize() async {
    try {
      await windowManager.minimize();
    } catch (_) {
      // Ignore.
    }
  }

  Future<void> _close() async {
    try {
      await windowManager.close();
    } catch (_) {
      // Ignore.
    }
  }

  void _startDragging() {
    try {
      windowManager.startDragging();
    } catch (_) {
      // Dragging is unavailable before the native window is ready.
    }
  }

  @override
  Widget build(BuildContext context) {
    return Directionality(
      textDirection: TextDirection.ltr,
      child: Material(
        color: const Color(0xFF090A0F),
        child: SizedBox(
          height: widget.height,
          child: Row(
            children: [
              const SizedBox(width: 14),
              Image.asset(
                'assets/brand/app_icon_transparent.png',
                width: 18,
                height: 18,
              ),
              const SizedBox(width: 8),
              Text(
                'SpaceSound',
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  letterSpacing: 0.2,
                  color: Colors.white.withValues(alpha: 0.64),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onPanStart: (_) => _startDragging(),
                  onDoubleTap: _toggleMaximize,
                  child: const SizedBox.expand(),
                ),
              ),
              _WindowButton(
                key: const ValueKey('window_minimize'),
                icon: Icons.remove_rounded,
                tooltip: 'Minimize',
                height: widget.height,
                onTap: _minimize,
              ),
              _WindowButton(
                key: const ValueKey('window_maximize'),
                icon: _maximized
                    ? Icons.filter_none_rounded
                    : Icons.crop_square_rounded,
                tooltip: _maximized ? 'Restore' : 'Maximize',
                height: widget.height,
                onTap: _toggleMaximize,
              ),
              _WindowButton(
                key: const ValueKey('window_close'),
                icon: Icons.close_rounded,
                tooltip: 'Close',
                height: widget.height,
                danger: true,
                onTap: _close,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _WindowButton extends StatefulWidget {
  const _WindowButton({
    super.key,
    required this.icon,
    required this.tooltip,
    required this.height,
    required this.onTap,
    this.danger = false,
  });

  final IconData icon;
  final String tooltip;
  final double height;
  final VoidCallback onTap;
  final bool danger;

  @override
  State<_WindowButton> createState() => _WindowButtonState();
}

class _WindowButtonState extends State<_WindowButton> {
  bool _hovering = false;

  @override
  Widget build(BuildContext context) {
    final background = _hovering
        ? (widget.danger
              ? const Color(0xFFE5484D)
              : Colors.white.withValues(alpha: 0.12))
        : Colors.transparent;
    final foreground = _hovering ? Colors.white : const Color(0xFF9CA3AF);
    return Semantics(
      button: true,
      label: widget.tooltip,
      child: MouseRegion(
        onEnter: (_) => setState(() => _hovering = true),
        onExit: (_) => setState(() => _hovering = false),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: widget.onTap,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 140),
            curve: Curves.easeOut,
            width: 46,
            height: widget.height,
            color: background,
            child: Icon(widget.icon, size: 17, color: foreground),
          ),
        ),
      ),
    );
  }
}

class _TitleBarListener extends WindowListener {
  _TitleBarListener({required this.onMaximize, required this.onUnmaximize});

  final VoidCallback onMaximize;
  final VoidCallback onUnmaximize;

  @override
  void onWindowMaximize() => onMaximize();

  @override
  void onWindowUnmaximize() => onUnmaximize();
}
