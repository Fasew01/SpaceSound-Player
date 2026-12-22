import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:spacesound/core/network/proxy_config.dart';
import 'package:spacesound/core/storage/settings_repository.dart';

/// Settings storage. Must be overridden in `main()`.
final settingsRepositoryProvider = Provider<SettingsRepository>(
  (ref) => throw StateError('settingsRepositoryProvider is not overridden'),
);

/// Settings that survive a restart.
final class SettingsNotifier extends Notifier<AppSettings> {
  @override
  AppSettings build() => ref.watch(settingsRepositoryProvider).load();

  /// Switches the OLED theme on or off.
  void setOled(bool enabled) => _update(state.copyWith(oled: enabled));

  /// Changes the UI language.
  void setLanguage(AppLanguage language) =>
      _update(state.copyWith(language: language));

  /// Replaces the proxy settings.
  void setProxy(ProxyConfig proxy) => _update(state.copyWith(proxy: proxy));

  /// Changes the cover cache limit, in megabytes.
  void setCoverCacheLimit(int megabytes) =>
      _update(state.copyWith(coverCacheLimitMb: megabytes));

  /// Saves the favorite genres chosen during onboarding.
  void setFavoriteGenres(List<String> genres) =>
      _update(state.copyWith(favoriteGenres: genres));

  /// Saves the favorite artists chosen during onboarding.
  void setFavoriteArtists(List<String> artists) =>
      _update(state.copyWith(favoriteArtists: artists));

  /// Marks the onboarding picker as completed.
  void setOnboardingDone(bool done) =>
      _update(state.copyWith(onboardingDone: done));

  /// Changes the preferred audio source order.
  void setSourcePriority(SourcePriority priority) =>
      _update(state.copyWith(sourcePriority: priority));

  /// Turns the mobile data saver on or off.
  void setMobileDataSaver(bool enabled) =>
      _update(state.copyWith(mobileDataSaver: enabled));

  /// Turns minimize-to-tray on window close on or off (desktop).
  void setMinimizeToTrayOnClose(bool enabled) =>
      _update(state.copyWith(minimizeToTrayOnClose: enabled));

  /// Changes the desktop UI scale choice.
  void setUiScale(AppUiScale scale) => _update(state.copyWith(uiScale: scale));

  void _update(AppSettings next) {
    state = next;
    unawaited(ref.read(settingsRepositoryProvider).save(next));
  }
}

/// Current settings.
final settingsProvider = NotifierProvider<SettingsNotifier, AppSettings>(
  SettingsNotifier.new,
);

/// `true` when the OLED theme is on.
final oledModeProvider = Provider<bool>(
  (ref) => ref.watch(settingsProvider).oled,
);

/// Current proxy settings.
final proxyProvider = Provider<ProxyConfig>(
  (ref) => ref.watch(settingsProvider).proxy,
);
