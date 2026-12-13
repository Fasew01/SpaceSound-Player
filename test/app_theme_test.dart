import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:spacesound/core/theme/app_theme.dart';

void main() {
  test('dark theme uses the space background', () {
    final theme = AppTheme.dark();
    expect(theme.brightness, Brightness.dark);
    expect(theme.colorScheme.primary, isNotNull);
    expect(theme.scaffoldBackgroundColor, AppTheme.spaceBackground);
  });

  test('OLED theme uses pure black', () {
    final theme = AppTheme.dark(oled: true);
    expect(theme.scaffoldBackgroundColor, Colors.black);
  });
}
