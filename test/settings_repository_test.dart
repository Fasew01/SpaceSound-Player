import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:spacesound/core/network/proxy_config.dart';
import 'package:spacesound/core/storage/settings_repository.dart';

void main() {
  test('defaults are dark theme, system language and no proxy', () async {
    SharedPreferences.setMockInitialValues({});
    final repo = SettingsRepository(
      prefs: await SharedPreferences.getInstance(),
    );

    final settings = repo.load();

    expect(settings.oled, isFalse);
    expect(settings.language, AppLanguage.system);
    expect(settings.proxy.isEnabled, isFalse);
  });

  test('settings survive a reload', () async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    String? savedPassword;
    final repo = SettingsRepository(
      prefs: prefs,
      readProxyPassword: () async => savedPassword,
      writeProxyPassword: (value) async => savedPassword = value,
    );

    await repo.save(
      const AppSettings(
        oled: true,
        language: AppLanguage.en,
        proxy: ProxyConfig(
          kind: ProxyKind.socks5,
          host: '127.0.0.1',
          port: 10808,
          username: 'user',
        ),
      ),
      proxyPassword: 'secret',
    );

    final reloaded = SettingsRepository(prefs: prefs).load();

    expect(reloaded.oled, isTrue);
    expect(reloaded.language, AppLanguage.en);
    expect(reloaded.proxy.kind, ProxyKind.socks5);
    expect(reloaded.proxy.host, '127.0.0.1');
    expect(reloaded.proxy.port, 10808);
    expect(reloaded.proxy.username, 'user');
    expect(savedPassword, 'secret');
    expect(await repo.proxyPassword(), 'secret');
  });

  test('moves a plain proxy password into secure storage once', () async {
    SharedPreferences.setMockInitialValues({'proxy.password': 'legacy'});
    final prefs = await SharedPreferences.getInstance();
    String? secureValue;

    await SettingsRepository.migrateLegacyProxyPassword(
      prefs,
      readSecure: () async => secureValue,
      writeSecure: (value) async => secureValue = value,
    );

    expect(secureValue, 'legacy');
    expect(prefs.getString('proxy.password'), isNull);
  });

  test(
    'migration keeps the password that is already in secure storage',
    () async {
      SharedPreferences.setMockInitialValues({'proxy.password': 'legacy'});
      final prefs = await SharedPreferences.getInstance();
      String? secureValue = 'current';

      await SettingsRepository.migrateLegacyProxyPassword(
        prefs,
        readSecure: () async => secureValue,
        writeSecure: (value) async => secureValue = value,
      );

      expect(secureValue, 'current');
      expect(prefs.getString('proxy.password'), isNull);
    },
  );
}
