import 'dart:async';

/// Handles the desktop window close button: either hides to the system tray
/// (music keeps playing) or performs a full shutdown and exits.
final class WindowCloseController {
  /// Creates the controller.
  WindowCloseController({required this.hideToTray, required this.exitApp});

  /// Hides the window to the tray.
  final Future<void> Function() hideToTray;

  /// Fully shuts down the app and exits the process.
  final Future<void> Function() exitApp;

  bool _handling = false;

  /// Handles one close request according to [minimizeToTray]. Repeated close
  /// events while one is still running are ignored.
  Future<void> handleClose({required bool minimizeToTray}) async {
    if (_handling) return;
    _handling = true;
    try {
      if (minimizeToTray) {
        await hideToTray();
      } else {
        await exitApp();
      }
    } finally {
      _handling = false;
    }
  }
}

/// Convenience wrapper for listeners that only get a callback.
void handleWindowCloseEvent(
  WindowCloseController controller, {
  required bool minimizeToTray,
}) {
  unawaited(controller.handleClose(minimizeToTray: minimizeToTray));
}
