import 'package:material_ui/material_ui.dart';

/// Application themes. Dark is the default (section 8.1).
abstract final class AppTheme {
  static const Color _seed = Color(0xFF7C4DFF);

  /// Dark Material 3 theme used by the app.
  static ThemeData get dark {
    final colorScheme = ColorScheme.fromSeed(
      seedColor: _seed,
      brightness: Brightness.dark,
    );
    return ThemeData(
      useMaterial3: true,
      brightness: Brightness.dark,
      colorScheme: colorScheme,
      scaffoldBackgroundColor: colorScheme.surface,
    );
  }
}
