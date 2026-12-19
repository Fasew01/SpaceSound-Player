import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Whether the app window is visible, restored and focused.
///
/// Animation-heavy screens (My Space) watch this and stop their tickers when
/// the window is minimized, hidden to the tray, or loses focus.
final class WindowActivityNotifier extends Notifier<bool> {
  @override
  bool build() => true;

  /// Updates the active state.
  void setActive(bool active) {
    if (state != active) state = active;
  }
}

/// `true` while the window is active and foregrounded.
final appWindowActiveProvider = NotifierProvider<WindowActivityNotifier, bool>(
  WindowActivityNotifier.new,
);

/// Whether the window is currently visible on screen (not minimized or hidden
/// to the tray). Distinct from [appWindowActiveProvider], which also tracks
/// keyboard focus.
final class WindowVisibleNotifier extends Notifier<bool> {
  @override
  bool build() => true;

  /// Updates the visible state.
  void setVisible(bool visible) {
    if (state != visible) state = visible;
  }
}

/// `true` while the window is visible on screen.
final appWindowVisibleProvider = NotifierProvider<WindowVisibleNotifier, bool>(
  WindowVisibleNotifier.new,
);
