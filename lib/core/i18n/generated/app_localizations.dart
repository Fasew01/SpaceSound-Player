import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:material_ui/material_ui.dart' show GlobalMaterialLocalizations;
import 'package:intl/intl.dart' as intl;

import 'app_localizations_en.dart';
import 'app_localizations_ru.dart';

// ignore_for_file: type=lint

/// Callers can lookup localized strings with an instance of AppLocalizations
/// returned by `AppLocalizations.of(context)`.
///
/// Applications need to include `AppLocalizations.delegate()` in their app's
/// `localizationDelegates` list, and the locales they support in the app's
/// `supportedLocales` list. For example:
///
/// ```dart
/// import 'generated/app_localizations.dart';
///
/// return MaterialApp(
///   localizationsDelegates: AppLocalizations.localizationsDelegates,
///   supportedLocales: AppLocalizations.supportedLocales,
///   home: MyApplicationHome(),
/// );
/// ```
///
/// ## Update pubspec.yaml
///
/// Please make sure to update your pubspec.yaml to include the following
/// packages:
///
/// ```yaml
/// dependencies:
///   # Internationalization support.
///   flutter_localizations:
///     sdk: flutter
///   intl: any # Use the pinned version from flutter_localizations
///
///   # Rest of dependencies
/// ```
///
/// ## iOS Applications
///
/// iOS applications define key application metadata, including supported
/// locales, in an Info.plist file that is built into the application bundle.
/// To configure the locales supported by your app, you’ll need to edit this
/// file.
///
/// First, open your project’s ios/Runner.xcworkspace Xcode workspace file.
/// Then, in the Project Navigator, open the Info.plist file under the Runner
/// project’s Runner folder.
///
/// Next, select the Information Property List item, select Add Item from the
/// Editor menu, then select Localizations from the pop-up menu.
///
/// Select and expand the newly-created Localizations item then, for each
/// locale your application supports, add a new item and select the locale
/// you wish to add from the pop-up menu in the Value field. This list should
/// be consistent with the languages listed in the AppLocalizations.supportedLocales
/// property.
abstract class AppLocalizations {
  AppLocalizations(String locale)
    : localeName = intl.Intl.canonicalizedLocale(locale.toString());

  final String localeName;

  static AppLocalizations of(BuildContext context) {
    return Localizations.of<AppLocalizations>(context, AppLocalizations)!;
  }

  static const LocalizationsDelegate<AppLocalizations> delegate =
      _AppLocalizationsDelegate();

  /// A list of this localizations delegate along with the default localizations
  /// delegates.
  ///
  /// Returns a list of localizations delegates containing this delegate along with
  /// GlobalMaterialLocalizations.delegates.
  ///
  /// Additional delegates can be added by appending to this list in
  /// MaterialApp. This list does not have to be used at all if a custom list
  /// of delegates is preferred or required.
  static const List<LocalizationsDelegate<dynamic>> localizationsDelegates =
      <LocalizationsDelegate<dynamic>>[
        delegate,
        ...GlobalMaterialLocalizations.delegates,
      ];

  /// A list of this localizations delegate's supported locales.
  static const List<Locale> supportedLocales = <Locale>[
    Locale('en'),
    Locale('ru'),
  ];

  /// Название приложения
  ///
  /// In ru, this message translates to:
  /// **'SpaceSound'**
  String get appTitle;

  /// Короткое описание приложения
  ///
  /// In ru, this message translates to:
  /// **'Музыкальный плеер-агрегатор'**
  String get appTagline;

  /// No description provided for @navMySpace.
  ///
  /// In ru, this message translates to:
  /// **'Мой космос'**
  String get navMySpace;

  /// No description provided for @navSearch.
  ///
  /// In ru, this message translates to:
  /// **'Поиск'**
  String get navSearch;

  /// No description provided for @navLibrary.
  ///
  /// In ru, this message translates to:
  /// **'Медиатека'**
  String get navLibrary;

  /// No description provided for @navSettings.
  ///
  /// In ru, this message translates to:
  /// **'Настройки'**
  String get navSettings;

  /// No description provided for @mySpaceEmptyTitle.
  ///
  /// In ru, this message translates to:
  /// **'Пока пусто'**
  String get mySpaceEmptyTitle;

  /// No description provided for @mySpaceEmptyBody.
  ///
  /// In ru, this message translates to:
  /// **'Здесь появятся рекомендации и очередь воспроизведения.'**
  String get mySpaceEmptyBody;

  /// No description provided for @searchHint.
  ///
  /// In ru, this message translates to:
  /// **'Трек, артист или альбом'**
  String get searchHint;

  /// No description provided for @searchEmptyTitle.
  ///
  /// In ru, this message translates to:
  /// **'Введите запрос'**
  String get searchEmptyTitle;

  /// No description provided for @searchEmptyBody.
  ///
  /// In ru, this message translates to:
  /// **'Поиск по источникам подключим на шаге 6.'**
  String get searchEmptyBody;

  /// No description provided for @libraryEmptyTitle.
  ///
  /// In ru, this message translates to:
  /// **'Нет сохранённой музыки'**
  String get libraryEmptyTitle;

  /// No description provided for @libraryEmptyBody.
  ///
  /// In ru, this message translates to:
  /// **'Лайки и история появятся позже.'**
  String get libraryEmptyBody;

  /// No description provided for @settingsAppearance.
  ///
  /// In ru, this message translates to:
  /// **'Оформление'**
  String get settingsAppearance;

  /// No description provided for @settingsOled.
  ///
  /// In ru, this message translates to:
  /// **'OLED-чёрный'**
  String get settingsOled;

  /// No description provided for @settingsOledSubtitle.
  ///
  /// In ru, this message translates to:
  /// **'Чистый чёрный фон вместо тёмно-синего'**
  String get settingsOledSubtitle;

  /// No description provided for @settingsSource.
  ///
  /// In ru, this message translates to:
  /// **'Источник музыки'**
  String get settingsSource;

  /// No description provided for @settingsSourceAuto.
  ///
  /// In ru, this message translates to:
  /// **'Авто'**
  String get settingsSourceAuto;

  /// No description provided for @settingsSourceSoon.
  ///
  /// In ru, this message translates to:
  /// **'Переключатель появится на шаге 4'**
  String get settingsSourceSoon;

  /// No description provided for @settingsDiagnostics.
  ///
  /// In ru, this message translates to:
  /// **'Диагностика'**
  String get settingsDiagnostics;

  /// No description provided for @settingsDiagnosticsSoon.
  ///
  /// In ru, this message translates to:
  /// **'Экран появится в Фазе 1'**
  String get settingsDiagnosticsSoon;
}

class _AppLocalizationsDelegate
    extends LocalizationsDelegate<AppLocalizations> {
  const _AppLocalizationsDelegate();

  @override
  Future<AppLocalizations> load(Locale locale) {
    return SynchronousFuture<AppLocalizations>(lookupAppLocalizations(locale));
  }

  @override
  bool isSupported(Locale locale) =>
      <String>['en', 'ru'].contains(locale.languageCode);

  @override
  bool shouldReload(_AppLocalizationsDelegate old) => false;
}

AppLocalizations lookupAppLocalizations(Locale locale) {
  // Lookup logic when only language code is specified.
  switch (locale.languageCode) {
    case 'en':
      return AppLocalizationsEn();
    case 'ru':
      return AppLocalizationsRu();
  }

  throw FlutterError(
    'AppLocalizations.delegate failed to load unsupported locale "$locale". This is likely '
    'an issue with the localizations generation tool. Please file an issue '
    'on GitHub with a reproducible sample app and the gen-l10n configuration '
    'that was used.',
  );
}
