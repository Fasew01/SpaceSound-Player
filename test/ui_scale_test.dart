import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:spacesound/core/storage/settings_repository.dart';

void main() {
  test('auto UI scale follows the 2K/4K breakpoints', () {
    expect(uiScaleMultiplier(AppUiScale.auto, 1599), 1.0);
    expect(uiScaleMultiplier(AppUiScale.auto, 1600), 1.12);
    expect(uiScaleMultiplier(AppUiScale.auto, 2199), 1.12);
    expect(uiScaleMultiplier(AppUiScale.auto, 2200), 1.20);
    expect(uiScaleMultiplier(AppUiScale.auto, 3840), 1.20);
  });

  test('manual UI scale choices override the automatic multiplier', () {
    expect(uiScaleMultiplier(AppUiScale.percent100, 2560), 1.0);
    expect(uiScaleMultiplier(AppUiScale.percent115, 1280), 1.15);
    expect(uiScaleMultiplier(AppUiScale.percent130, 1280), 1.30);
  });

  test('UI scale choice is persisted and restored', () async {
    SharedPreferences.setMockInitialValues({
      'settings.uiScale': AppUiScale.percent130.name,
    });
    final prefs = await SharedPreferences.getInstance();
    final repository = SettingsRepository(prefs: prefs);
    expect(repository.load().uiScale, AppUiScale.percent130);

    await repository.save(const AppSettings(uiScale: AppUiScale.percent115));
    expect(repository.load().uiScale, AppUiScale.percent115);
    expect(prefs.getString('settings.uiScale'), 'percent115');
  });
}
