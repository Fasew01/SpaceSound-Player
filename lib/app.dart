import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:spacesound/core/i18n/generated/app_localizations.dart';
import 'package:spacesound/core/providers/settings_providers.dart';
import 'package:spacesound/core/router/app_router.dart';
import 'package:spacesound/core/storage/settings_repository.dart';
import 'package:spacesound/core/theme/app_theme.dart';

/// Root widget: theme, localization and routing.
class SpaceSoundApp extends ConsumerWidget {
  /// Creates the app. [locale] pins the UI language, used by tests.
  const SpaceSoundApp({super.key, this.locale});

  /// Fixed UI language; `null` means "take it from the settings".
  final Locale? locale;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final router = ref.watch(routerProvider);
    final settings = ref.watch(settingsProvider);
    return MaterialApp.router(
      title: 'SpaceSound',
      debugShowCheckedModeBanner: false,
      theme: AppTheme.dark(oled: settings.oled),
      routerConfig: router,
      locale: locale ?? _localeFor(settings.language),
      localeListResolutionCallback: _resolveLocale,
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
    );
  }

  Locale? _localeFor(AppLanguage language) => switch (language) {
    AppLanguage.ru => const Locale('ru'),
    AppLanguage.en => const Locale('en'),
    AppLanguage.system => null,
  };

  /// Russian is the default; English is used when the system asks for it.
  Locale _resolveLocale(
    List<Locale>? systemLocales,
    Iterable<Locale> supported,
  ) {
    for (final locale in systemLocales ?? const <Locale>[]) {
      if (locale.languageCode == 'en') return const Locale('en');
      if (locale.languageCode == 'ru') return const Locale('ru');
    }
    return const Locale('ru');
  }
}
