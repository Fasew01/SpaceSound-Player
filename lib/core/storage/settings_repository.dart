import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:spacesound/core/network/proxy_config.dart';

/// UI language choice.
enum AppLanguage { system, ru, en }

/// Settings that survive a restart (spec 8.7).
final class AppSettings {
  /// Creates settings with defaults: dark theme, system language, no proxy.
  const AppSettings({
    this.oled = false,
    this.language = AppLanguage.system,
    this.proxy = ProxyConfig.none,
    this.coverCacheLimitMb = 200,
  });

  /// OLED black background.
  final bool oled;

  /// UI language.
  final AppLanguage language;

  /// Proxy settings without the password.
  final ProxyConfig proxy;

  /// Disk cache limit for album covers, in megabytes.
  final int coverCacheLimitMb;

  /// Copy with changed fields.
  AppSettings copyWith({
    bool? oled,
    AppLanguage? language,
    ProxyConfig? proxy,
    int? coverCacheLimitMb,
  }) => AppSettings(
    oled: oled ?? this.oled,
    language: language ?? this.language,
    proxy: proxy ?? this.proxy,
    coverCacheLimitMb: coverCacheLimitMb ?? this.coverCacheLimitMb,
  );
}

/// Reads and writes settings: preferences for plain values, secure storage
/// for the proxy password (spec 4.5).
final class SettingsRepository {
  /// Creates the repository. Password callbacks are injectable for tests.
  SettingsRepository({
    required this.prefs,
    this.readProxyPassword,
    this.writeProxyPassword,
  });

  static const String _oledKey = 'settings.oled';
  static const String _languageKey = 'settings.language';
  static const String _proxyKindKey = 'proxy.kind';
  static const String _proxyHostKey = 'proxy.host';
  static const String _proxyPortKey = 'proxy.port';
  static const String _proxyUserKey = 'proxy.username';
  static const String _proxyPasswordKey = 'proxy.password';
  static const String _coverCacheLimitKey = 'settings.coverCacheLimitMb';

  /// Plain preferences.
  final SharedPreferences prefs;

  /// Reads the proxy password from secure storage.
  final Future<String?> Function()? readProxyPassword;

  /// Writes the proxy password to secure storage.
  final Future<void> Function(String value)? writeProxyPassword;

  /// Opens the real storage: preferences plus the platform key store.
  static Future<SettingsRepository> create() async {
    const secure = FlutterSecureStorage();
    return SettingsRepository(
      prefs: await SharedPreferences.getInstance(),
      readProxyPassword: () => secure.read(key: _proxyPasswordKey),
      writeProxyPassword: (value) =>
          secure.write(key: _proxyPasswordKey, value: value),
    );
  }

  /// Reads the saved settings. Missing values fall back to defaults.
  AppSettings load() {
    final kind = ProxyKind.values.firstWhere(
      (value) => value.name == prefs.getString(_proxyKindKey),
      orElse: () => ProxyKind.http,
    );
    return AppSettings(
      oled: prefs.getBool(_oledKey) ?? false,
      coverCacheLimitMb: prefs.getInt(_coverCacheLimitKey) ?? 200,
      language: AppLanguage.values.firstWhere(
        (value) => value.name == prefs.getString(_languageKey),
        orElse: () => AppLanguage.system,
      ),
      proxy: ProxyConfig(
        kind: kind,
        host: prefs.getString(_proxyHostKey) ?? '',
        port: prefs.getInt(_proxyPortKey) ?? 0,
        username: prefs.getString(_proxyUserKey),
      ),
    );
  }

  /// Saves [settings]. The password is written only when it is not empty.
  Future<void> save(AppSettings settings, {String? proxyPassword}) async {
    await prefs.setBool(_oledKey, settings.oled);
    await prefs.setInt(_coverCacheLimitKey, settings.coverCacheLimitMb);
    await prefs.setString(_languageKey, settings.language.name);
    await prefs.setString(_proxyKindKey, settings.proxy.kind.name);
    await prefs.setString(_proxyHostKey, settings.proxy.host);
    await prefs.setInt(_proxyPortKey, settings.proxy.port);
    final user = settings.proxy.username;
    if (user == null || user.isEmpty) {
      await prefs.remove(_proxyUserKey);
    } else {
      await prefs.setString(_proxyUserKey, user);
    }
    if (proxyPassword != null && proxyPassword.isNotEmpty) {
      await writeProxyPassword?.call(proxyPassword);
    }
  }

  /// Reads the proxy password from secure storage.
  Future<String?> proxyPassword() async => readProxyPassword?.call();
}
