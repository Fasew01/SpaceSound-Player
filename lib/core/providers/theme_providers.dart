import 'package:flutter_riverpod/flutter_riverpod.dart';

/// OLED mode: pure black background instead of the dark space one (8.1).
final class OledModeNotifier extends Notifier<bool> {
  @override
  bool build() => false;

  /// Switches OLED mode on or off.
  void set(bool enabled) => state = enabled;
}

/// `true` when the OLED theme is on. Saved to settings in step 5.
final oledModeProvider = NotifierProvider<OledModeNotifier, bool>(
  OledModeNotifier.new,
);
