import 'package:material_ui/material_ui.dart';

/// Application themes. Dark is the default, with an optional OLED variant
/// (section 8.1).
abstract final class AppTheme {
  /// Accent seed colour of the app.
  static const Color seed = Color(0xFF7C4DFF);

  /// Deep space background.
  static const Color spaceBackground = Color(0xFF0B0E17);

  /// Raised surface on top of [spaceBackground].
  static const Color spaceSurface = Color(0xFF141A2A);

  /// Dark Material 3 theme. [oled] replaces the background with pure black.
  static ThemeData dark({bool oled = false}) {
    final base = ColorScheme.fromSeed(
      seedColor: seed,
      brightness: Brightness.dark,
    );
    final background = oled ? Colors.black : spaceBackground;
    final colorScheme = base.copyWith(
      surface: background,
      surfaceContainer: oled ? Colors.black : spaceSurface,
      surfaceContainerHigh: oled ? const Color(0xFF0A0A0A) : spaceSurface,
    );

    return ThemeData(
      useMaterial3: true,
      brightness: Brightness.dark,
      fontFamily: 'Manrope',
      colorScheme: colorScheme,
      scaffoldBackgroundColor: background,
      appBarTheme: AppBarTheme(
        backgroundColor: background,
        surfaceTintColor: Colors.transparent,
        centerTitle: false,
      ),
      cardTheme: CardThemeData(
        color: colorScheme.surfaceContainerHigh,
        elevation: 0,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      ),
      navigationBarTheme: NavigationBarThemeData(
        backgroundColor: colorScheme.surfaceContainer,
        indicatorColor: colorScheme.primaryContainer,
        labelBehavior: NavigationDestinationLabelBehavior.alwaysShow,
      ),
      navigationRailTheme: NavigationRailThemeData(
        backgroundColor: colorScheme.surfaceContainer,
        indicatorColor: colorScheme.primaryContainer,
        labelType: NavigationRailLabelType.all,
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: colorScheme.surfaceContainerHigh,
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: BorderSide.none,
        ),
      ),
      listTileTheme: ListTileThemeData(iconColor: colorScheme.onSurfaceVariant),
    );
  }
}
