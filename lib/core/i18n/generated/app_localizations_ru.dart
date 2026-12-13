// ignore: unused_import
import 'package:intl/intl.dart' as intl;

import 'app_localizations.dart';

// ignore_for_file: type=lint

/// The translations for Russian (`ru`).
class AppLocalizationsRu extends AppLocalizations {
  AppLocalizationsRu([String locale = 'ru']) : super(locale);

  @override
  String get appTitle => 'SpaceSound';

  @override
  String get appTagline => 'Музыкальный плеер-агрегатор';

  @override
  String get navMySpace => 'Мой космос';

  @override
  String get navSearch => 'Поиск';

  @override
  String get navLibrary => 'Медиатека';

  @override
  String get navSettings => 'Настройки';

  @override
  String get mySpaceEmptyTitle => 'Пока пусто';

  @override
  String get mySpaceEmptyBody =>
      'Здесь появятся рекомендации и очередь воспроизведения.';

  @override
  String get searchHint => 'Трек, артист или альбом';

  @override
  String get searchEmptyTitle => 'Введите запрос';

  @override
  String get searchEmptyBody => 'Поиск по источникам подключим на шаге 6.';

  @override
  String get libraryEmptyTitle => 'Нет сохранённой музыки';

  @override
  String get libraryEmptyBody => 'Лайки и история появятся позже.';

  @override
  String get settingsAppearance => 'Оформление';

  @override
  String get settingsOled => 'OLED-чёрный';

  @override
  String get settingsOledSubtitle => 'Чистый чёрный фон вместо тёмно-синего';

  @override
  String get settingsSource => 'Источник музыки';

  @override
  String get settingsSourceAuto => 'Авто';

  @override
  String get settingsSourceSoon => 'Переключатель появится на шаге 4';

  @override
  String get settingsDiagnostics => 'Диагностика';

  @override
  String get settingsDiagnosticsSoon => 'Экран появится в Фазе 1';
}
