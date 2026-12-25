import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:spacesound/core/network/proxy_config.dart';

/// UI language choice.
enum AppLanguage { system, ru, en }

/// Preferred audio source order.
enum SourcePriority { auto, youtubeFirst, audiusFirst, soundcloudOnly }

/// Desktop UI scale choice: automatic for 2K/4K widths or a fixed multiplier.
enum AppUiScale {
  /// 1.0 below 1600 px, 1.12 at 1600-2199 px, 1.20 at 2200 px and wider.
  auto,

  /// Fixed 100%.
  percent100,

  /// Fixed 115%.
  percent115,

  /// Fixed 130%.
  percent130,
}

/// Resolves the effective UI scale multiplier for [scale] at window [width].
double uiScaleMultiplier(AppUiScale scale, double width) => switch (scale) {
  AppUiScale.auto =>
    width >= 2200
        ? 1.20
        : width >= 1600
        ? 1.12
        : 1.0,
  AppUiScale.percent100 => 1.0,
  AppUiScale.percent115 => 1.15,
  AppUiScale.percent130 => 1.30,
};

/// Settings that survive a restart (spec 8.7).
final class AppSettings {
  /// Creates settings with defaults: dark theme, system language, no proxy.
  const AppSettings({
    this.oled = false,
    this.language = AppLanguage.system,
    this.proxy = ProxyConfig.none,
    this.coverCacheLimitMb = 200,
    this.favoriteGenres = const <String>[],
    this.favoriteArtists = const <String>[],
    this.onboardingDone = false,
    this.sourcePriority = SourcePriority.auto,
    this.volume = 1.0,
    this.muted = false,
    this.mobileDataSaver = false,
    this.minimizeToTrayOnClose = true,
    this.uiScale = AppUiScale.auto,
  });

  /// OLED black background.
  final bool oled;

  /// UI language.
  final AppLanguage language;

  /// Proxy settings without the password.
  final ProxyConfig proxy;

  /// Disk cache limit for album covers, in megabytes.
  final int coverCacheLimitMb;

  /// Favorite genres chosen during onboarding.
  final List<String> favoriteGenres;

  /// Favorite artists chosen during onboarding; used as recommendation seeds.
  final List<String> favoriteArtists;

  /// Whether the onboarding picker has been completed.
  final bool onboardingDone;

  /// Preferred audio source order.
  final SourcePriority sourcePriority;

  /// Last player volume, from 0.0 to 1.0.
  final double volume;

  /// `true` when the player was muted.
  final bool muted;

  /// Mobile: use lower bitrate on long tracks to save traffic.
  final bool mobileDataSaver;

  /// Desktop: closing the window hides it to the system tray instead of
  /// quitting. On by default on PC.
  final bool minimizeToTrayOnClose;

  /// Desktop UI scale choice (auto for 2K/4K or a fixed multiplier).
  final AppUiScale uiScale;

  /// Copy with changed fields.
  AppSettings copyWith({
    bool? oled,
    AppLanguage? language,
    ProxyConfig? proxy,
    int? coverCacheLimitMb,
    List<String>? favoriteGenres,
    List<String>? favoriteArtists,
    bool? onboardingDone,
    SourcePriority? sourcePriority,
    double? volume,
    bool? muted,
    bool? mobileDataSaver,
    bool? minimizeToTrayOnClose,
    AppUiScale? uiScale,
  }) => AppSettings(
    oled: oled ?? this.oled,
    language: language ?? this.language,
    proxy: proxy ?? this.proxy,
    coverCacheLimitMb: coverCacheLimitMb ?? this.coverCacheLimitMb,
    favoriteGenres: favoriteGenres ?? this.favoriteGenres,
    favoriteArtists: favoriteArtists ?? this.favoriteArtists,
    onboardingDone: onboardingDone ?? this.onboardingDone,
    sourcePriority: sourcePriority ?? this.sourcePriority,
    volume: volume ?? this.volume,
    muted: muted ?? this.muted,
    mobileDataSaver: mobileDataSaver ?? this.mobileDataSaver,
    minimizeToTrayOnClose: minimizeToTrayOnClose ?? this.minimizeToTrayOnClose,
    uiScale: uiScale ?? this.uiScale,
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
  static const String _favoriteGenresKey = 'settings.favoriteGenres';
  static const String _favoriteArtistsKey = 'settings.favoriteArtists';
  static const String _onboardingDoneKey = 'settings.onboardingDone';
  static const String _sourcePriorityKey = 'settings.sourcePriority';
  static const String _volumeKey = 'player.volume';
  static const String _mutedKey = 'player.muted';
  static const String _mobileDataSaverKey = 'settings.mobileDataSaver';
  static const String _minimizeToTrayKey = 'settings.minimizeToTrayOnClose';
  static const String _uiScaleKey = 'settings.uiScale';
  static const String _adaptiveScorerKey = 'sources.adaptiveScorer';

  /// Default volume when nothing is stored yet.
  static const double defaultVolume = 1.0;

  /// Returns a safe volume in the 0.0..1.0 range.
  ///
  /// Missing, non-finite and out-of-range values from disk fall back to
  /// [defaultVolume] or are clamped to the nearest valid bound.
  static double sanitizeVolume(num? raw, {double fallback = defaultVolume}) {
    if (raw == null) return fallback;
    final value = raw.toDouble();
    if (!value.isFinite) return fallback;
    return value.clamp(0.0, 1.0);
  }

  /// Plain preferences.
  final SharedPreferences prefs;

  /// Reads the proxy password from secure storage.
  final Future<String?> Function()? readProxyPassword;

  /// Writes the proxy password to secure storage.
  final Future<void> Function(String value)? writeProxyPassword;

  /// Opens the real storage: preferences plus the platform key store.
  static Future<SettingsRepository> create() async {
    const secure = FlutterSecureStorage();
    final prefs = await SharedPreferences.getInstance();
    await migrateLegacyProxyPassword(
      prefs,
      readSecure: () => secure.read(key: _proxyPasswordKey),
      writeSecure: (value) =>
          secure.write(key: _proxyPasswordKey, value: value),
    );
    return SettingsRepository(
      prefs: prefs,
      readProxyPassword: () => secure.read(key: _proxyPasswordKey),
      writeProxyPassword: (value) =>
          secure.write(key: _proxyPasswordKey, value: value),
    );
  }

  /// Moves a proxy password that an old build kept in plain preferences into
  /// the secure store.
  ///
  /// The plain copy is always removed when it is found. A password that is
  /// already in the secure store wins, so the soft migration never resets a
  /// saved setting.
  static Future<void> migrateLegacyProxyPassword(
    SharedPreferences prefs, {
    required Future<String?> Function() readSecure,
    required Future<void> Function(String value) writeSecure,
  }) async {
    final legacy = prefs.getString(_proxyPasswordKey);
    if (legacy == null || legacy.isEmpty) return;
    try {
      final existing = await readSecure();
      if (existing == null || existing.isEmpty) {
        await writeSecure(legacy);
      }
      await prefs.remove(_proxyPasswordKey);
    } catch (_) {
      // Secure storage may be unavailable; keep the value for another try.
    }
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
      favoriteGenres:
          prefs.getStringList(_favoriteGenresKey) ?? const <String>[],
      favoriteArtists:
          prefs.getStringList(_favoriteArtistsKey) ?? const <String>[],
      onboardingDone: prefs.getBool(_onboardingDoneKey) ?? false,
      sourcePriority: SourcePriority.values.firstWhere(
        (value) => value.name == prefs.getString(_sourcePriorityKey),
        orElse: () => SourcePriority.auto,
      ),
      volume: sanitizeVolume(prefs.getDouble(_volumeKey)),
      muted: prefs.getBool(_mutedKey) ?? false,
      mobileDataSaver: prefs.getBool(_mobileDataSaverKey) ?? false,
      minimizeToTrayOnClose: prefs.getBool(_minimizeToTrayKey) ?? true,
      uiScale: AppUiScale.values.firstWhere(
        (value) => value.name == prefs.getString(_uiScaleKey),
        orElse: () => AppUiScale.auto,
      ),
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
    await prefs.setStringList(_favoriteGenresKey, settings.favoriteGenres);
    await prefs.setStringList(_favoriteArtistsKey, settings.favoriteArtists);
    await prefs.setBool(_onboardingDoneKey, settings.onboardingDone);
    await prefs.setString(_sourcePriorityKey, settings.sourcePriority.name);
    await prefs.setDouble(_volumeKey, sanitizeVolume(settings.volume));
    await prefs.setBool(_mutedKey, settings.muted);
    await prefs.setBool(_mobileDataSaverKey, settings.mobileDataSaver);
    await prefs.setBool(_minimizeToTrayKey, settings.minimizeToTrayOnClose);
    await prefs.setString(_uiScaleKey, settings.uiScale.name);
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

  /// Loads the persisted [AdaptiveSourceScorer] snapshot, if any.
  String? loadAdaptiveScorer() => prefs.getString(_adaptiveScorerKey);

  /// Persists the [AdaptiveSourceScorer] snapshot so the next launch starts
  /// with the last known live source order.
  Future<void> saveAdaptiveScorer(String json) =>
      prefs.setString(_adaptiveScorerKey, json);

  /// Key for a per-track lyrics timing offset (seconds), stored in prefs.
  static String lyricsOffsetKey(String title, String artist) {
    final safeTitle = title.trim().toLowerCase();
    final safeArtist = artist.trim().toLowerCase();
    return 'lyrics.offset.$safeTitle|$safeArtist';
  }

  /// Reads the manual lyrics timing offset for [title] + [artist].
  double loadLyricsOffset(String title, String artist) {
    return prefs.getDouble(lyricsOffsetKey(title, artist)) ?? 0.0;
  }

  /// Persists the manual lyrics timing offset for [title] + [artist].
  Future<void> saveLyricsOffset(
    String title,
    String artist,
    double seconds,
  ) async {
    await prefs.setDouble(lyricsOffsetKey(title, artist), seconds);
  }

  /// Key for the chosen lyrics variant index of one track.
  static String lyricsVariantKey(String title, String artist) {
    final safeTitle = title.trim().toLowerCase();
    final safeArtist = artist.trim().toLowerCase();
    return 'lyrics.variant.$safeTitle|$safeArtist';
  }

  /// Reads the saved lyrics variant index for [title] + [artist].
  int loadLyricsVariant(String title, String artist) {
    final value = prefs.getInt(lyricsVariantKey(title, artist)) ?? 0;
    return value < 0 ? 0 : value;
  }

  /// Persists the chosen lyrics variant index for [title] + [artist].
  Future<void> saveLyricsVariant(String title, String artist, int index) async {
    await prefs.setInt(lyricsVariantKey(title, artist), index < 0 ? 0 : index);
  }

  /// Saves only the player volume and mute state, without touching the rest
  /// of the settings. Used by the debounced volume saver in the player.
  Future<void> savePlaybackVolume({
    required double volume,
    required bool muted,
  }) async {
    await prefs.setDouble(_volumeKey, sanitizeVolume(volume));
    await prefs.setBool(_mutedKey, muted);
  }
}
