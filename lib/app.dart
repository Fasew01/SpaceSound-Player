import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter/services.dart';
import 'package:flutter/gestures.dart' show kBackMouseButton;
import 'package:material_ui/material_ui.dart';
import 'package:spacesound/core/i18n/generated/app_localizations.dart';
import 'package:spacesound/core/providers/settings_providers.dart';
import 'package:spacesound/core/router/app_router.dart';
import 'package:spacesound/core/storage/settings_repository.dart';
import 'package:spacesound/core/theme/app_theme.dart';
import 'package:spacesound/features/player/presentation/player_shortcuts.dart';
import 'package:spacesound/shared/widgets/window_title_bar.dart';

/// Root widget: theme, localization and routing.
class SpaceSoundApp extends ConsumerWidget {
  /// Creates the app. [locale] pins the UI language, used by tests.
  const SpaceSoundApp({super.key, this.locale});

  /// Fixed UI language; `null` means \"take it from the settings\".
  final Locale? locale;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final router = ref.watch(routerProvider);
    final settings = ref.watch(settingsProvider);
    return Listener(
      onPointerDown: (event) {
        if ((event.buttons & kBackMouseButton) != 0) {
          final nav = rootNavigatorKey.currentState;
          if (nav != null && nav.canPop()) nav.pop();
        }
      },
      child: TweenAnimationBuilder<double>(
        tween: Tween<double>(begin: 0.0, end: 1.0),
        duration: const Duration(milliseconds: 300),
        curve: Curves.easeOut,
        child: MaterialApp.router(
          title: 'SpaceSound',
          debugShowCheckedModeBanner: false,
          theme: AppTheme.dark(oled: settings.oled),
          routerConfig: router,
          locale: locale ?? _localeFor(settings.language),
          localeListResolutionCallback: _resolveLocale,
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          shortcuts: <ShortcutActivator, Intent>{
            const SingleActivator(LogicalKeyboardKey.escape):
                const _BackIntent(),
          },
          actions: <Type, Action<Intent>>{_BackIntent: _BackAction()},
        ),
        builder: (context, value, child) {
          Widget content = PlaybackShortcutLayer(
            child: Opacity(opacity: value, child: child),
          );
          final scale = uiScaleMultiplier(
            settings.uiScale,
            MediaQuery.sizeOf(context).width,
          );
          if (scale != 1.0) {
            final media = MediaQuery.of(context);
            content = MediaQuery(
              data: media.copyWith(textScaler: TextScaler.linear(scale)),
              child: content,
            );
          }
          if (!AppWindowChrome.enabled) return content;
          return Column(
            children: [
              const WindowTitleBar(),
              Expanded(child: content),
            ],
          );
        },
      ),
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

class _BackIntent extends Intent {
  const _BackIntent();
}

class _BackAction extends ContextAction<_BackIntent> {
  @override
  Object? invoke(_BackIntent intent, [BuildContext? context]) {
    final ctx = context ?? rootNavigatorKey.currentContext;
    if (ctx != null && Navigator.canPop(ctx)) {
      Navigator.pop(ctx);
    }
    return null;
  }
}
