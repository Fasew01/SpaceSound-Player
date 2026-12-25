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
  /// **'My Space'**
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
  /// **'Лайкните трек или включите музыку — подборка соберётся сама.'**
  String get mySpaceEmptyBody;

  /// No description provided for @mySpaceLoadMore.
  ///
  /// In ru, this message translates to:
  /// **'Загрузить ещё'**
  String get mySpaceLoadMore;

  /// No description provided for @mySpaceEnd.
  ///
  /// In ru, this message translates to:
  /// **'Больше новых треков нет'**
  String get mySpaceEnd;

  /// No description provided for @moodAny.
  ///
  /// In ru, this message translates to:
  /// **'Обычное'**
  String get moodAny;

  /// No description provided for @moodCalm.
  ///
  /// In ru, this message translates to:
  /// **'Спокойно'**
  String get moodCalm;

  /// No description provided for @moodEnergy.
  ///
  /// In ru, this message translates to:
  /// **'Энергия'**
  String get moodEnergy;

  /// No description provided for @moodFocus.
  ///
  /// In ru, this message translates to:
  /// **'Фокус'**
  String get moodFocus;

  /// No description provided for @moodNight.
  ///
  /// In ru, this message translates to:
  /// **'Ночь'**
  String get moodNight;

  /// No description provided for @moodSleep.
  ///
  /// In ru, this message translates to:
  /// **'Для сна'**
  String get moodSleep;

  /// No description provided for @playerError.
  ///
  /// In ru, this message translates to:
  /// **'Не удалось включить этот трек'**
  String get playerError;

  /// No description provided for @playerNoConnection.
  ///
  /// In ru, this message translates to:
  /// **'Нет подключения к сети. Воспроизведение поставлено на паузу.'**
  String get playerNoConnection;

  /// No description provided for @lyricsTitle.
  ///
  /// In ru, this message translates to:
  /// **'Текст'**
  String get lyricsTitle;

  /// No description provided for @lyricsNotFound.
  ///
  /// In ru, this message translates to:
  /// **'Текста нет'**
  String get lyricsNotFound;

  /// No description provided for @lyricsVariantNext.
  ///
  /// In ru, this message translates to:
  /// **'Другой вариант текста'**
  String get lyricsVariantNext;

  /// No description provided for @searchHint.
  ///
  /// In ru, this message translates to:
  /// **'Трек, артист или альбом'**
  String get searchHint;

  /// No description provided for @searchNothing.
  ///
  /// In ru, this message translates to:
  /// **'Ничего не найдено'**
  String get searchNothing;

  /// No description provided for @searchNothingHint.
  ///
  /// In ru, this message translates to:
  /// **'Проверьте сеть на экране диагностики.'**
  String get searchNothingHint;

  /// No description provided for @searchPreview.
  ///
  /// In ru, this message translates to:
  /// **'отрывок'**
  String get searchPreview;

  /// No description provided for @searchRetry.
  ///
  /// In ru, this message translates to:
  /// **'Повторить'**
  String get searchRetry;

  /// No description provided for @searchFilterAll.
  ///
  /// In ru, this message translates to:
  /// **'Все'**
  String get searchFilterAll;

  /// No description provided for @searchFilterTracks.
  ///
  /// In ru, this message translates to:
  /// **'Треки'**
  String get searchFilterTracks;

  /// No description provided for @searchFilterArtists.
  ///
  /// In ru, this message translates to:
  /// **'Артисты'**
  String get searchFilterArtists;

  /// No description provided for @searchFilterAlbums.
  ///
  /// In ru, this message translates to:
  /// **'Альбомы'**
  String get searchFilterAlbums;

  /// No description provided for @playerNowPlaying.
  ///
  /// In ru, this message translates to:
  /// **'Сейчас играет'**
  String get playerNowPlaying;

  /// No description provided for @playerPlay.
  ///
  /// In ru, this message translates to:
  /// **'Играть'**
  String get playerPlay;

  /// No description provided for @playerPause.
  ///
  /// In ru, this message translates to:
  /// **'Пауза'**
  String get playerPause;

  /// No description provided for @playerNext.
  ///
  /// In ru, this message translates to:
  /// **'Следующий'**
  String get playerNext;

  /// No description provided for @playerPrevious.
  ///
  /// In ru, this message translates to:
  /// **'Предыдущий'**
  String get playerPrevious;

  /// No description provided for @playerAddToQueue.
  ///
  /// In ru, this message translates to:
  /// **'В очередь'**
  String get playerAddToQueue;

  /// No description provided for @playerLike.
  ///
  /// In ru, this message translates to:
  /// **'В избранное'**
  String get playerLike;

  /// No description provided for @playerUnlike.
  ///
  /// In ru, this message translates to:
  /// **'Убрать из избранного'**
  String get playerUnlike;

  /// No description provided for @playerDislike.
  ///
  /// In ru, this message translates to:
  /// **'Дизлайк'**
  String get playerDislike;

  /// No description provided for @playerUndislike.
  ///
  /// In ru, this message translates to:
  /// **'Убрать дизлайк'**
  String get playerUndislike;

  /// No description provided for @playerMinimize.
  ///
  /// In ru, this message translates to:
  /// **'Свернуть'**
  String get playerMinimize;

  /// No description provided for @queueTitle.
  ///
  /// In ru, this message translates to:
  /// **'Очередь'**
  String get queueTitle;

  /// No description provided for @queueEmptyTitle.
  ///
  /// In ru, this message translates to:
  /// **'Очередь пуста'**
  String get queueEmptyTitle;

  /// No description provided for @queueEmptyBody.
  ///
  /// In ru, this message translates to:
  /// **'Добавьте треки кнопкой «В очередь».'**
  String get queueEmptyBody;

  /// No description provided for @queueRemove.
  ///
  /// In ru, this message translates to:
  /// **'Убрать'**
  String get queueRemove;

  /// No description provided for @queueClear.
  ///
  /// In ru, this message translates to:
  /// **'Очистить очередь'**
  String get queueClear;

  /// No description provided for @searchEmptyTitle.
  ///
  /// In ru, this message translates to:
  /// **'Введите запрос'**
  String get searchEmptyTitle;

  /// No description provided for @searchEmptyBody.
  ///
  /// In ru, this message translates to:
  /// **'Введите минимум два символа.'**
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

  /// No description provided for @settingsGeneral.
  ///
  /// In ru, this message translates to:
  /// **'Общие'**
  String get settingsGeneral;

  /// No description provided for @settingsAppearance.
  ///
  /// In ru, this message translates to:
  /// **'Внешний вид'**
  String get settingsAppearance;

  /// No description provided for @settingsStorage.
  ///
  /// In ru, this message translates to:
  /// **'Хранилище'**
  String get settingsStorage;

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

  /// No description provided for @settingsLanguage.
  ///
  /// In ru, this message translates to:
  /// **'Язык'**
  String get settingsLanguage;

  /// No description provided for @languageSystem.
  ///
  /// In ru, this message translates to:
  /// **'Система'**
  String get languageSystem;

  /// No description provided for @languageRu.
  ///
  /// In ru, this message translates to:
  /// **'Русский'**
  String get languageRu;

  /// No description provided for @languageEn.
  ///
  /// In ru, this message translates to:
  /// **'English'**
  String get languageEn;

  /// No description provided for @settingsUiScale.
  ///
  /// In ru, this message translates to:
  /// **'Масштаб интерфейса'**
  String get settingsUiScale;

  /// No description provided for @uiScaleAuto.
  ///
  /// In ru, this message translates to:
  /// **'Авто'**
  String get uiScaleAuto;

  /// No description provided for @uiScale100.
  ///
  /// In ru, this message translates to:
  /// **'100%'**
  String get uiScale100;

  /// No description provided for @uiScale115.
  ///
  /// In ru, this message translates to:
  /// **'115%'**
  String get uiScale115;

  /// No description provided for @uiScale130.
  ///
  /// In ru, this message translates to:
  /// **'130%'**
  String get uiScale130;

  /// No description provided for @libraryLikes.
  ///
  /// In ru, this message translates to:
  /// **'Мне нравится'**
  String get libraryLikes;

  /// No description provided for @libraryHistory.
  ///
  /// In ru, this message translates to:
  /// **'История'**
  String get libraryHistory;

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
  /// **'SoundCloud + резервные маршруты'**
  String get settingsSourceSoon;

  /// No description provided for @settingsCovers.
  ///
  /// In ru, this message translates to:
  /// **'Обложки'**
  String get settingsCovers;

  /// No description provided for @settingsCoverCache.
  ///
  /// In ru, this message translates to:
  /// **'Кэш обложек, МБ'**
  String get settingsCoverCache;

  /// No description provided for @settingsMegabytesShort.
  ///
  /// In ru, this message translates to:
  /// **'МБ'**
  String get settingsMegabytesShort;

  /// No description provided for @settingsClearCoverCache.
  ///
  /// In ru, this message translates to:
  /// **'Очистить кэш обложек'**
  String get settingsClearCoverCache;

  /// No description provided for @backupTitle.
  ///
  /// In ru, this message translates to:
  /// **'Импорт и резервная копия'**
  String get backupTitle;

  /// No description provided for @backupImportPlaylist.
  ///
  /// In ru, this message translates to:
  /// **'Импорт плейлиста'**
  String get backupImportPlaylist;

  /// No description provided for @backupImport.
  ///
  /// In ru, this message translates to:
  /// **'Импорт'**
  String get backupImport;

  /// No description provided for @backupExport.
  ///
  /// In ru, this message translates to:
  /// **'Экспорт профиля'**
  String get backupExport;

  /// No description provided for @backupExportButton.
  ///
  /// In ru, this message translates to:
  /// **'Экспортировать'**
  String get backupExportButton;

  /// No description provided for @backupImportFile.
  ///
  /// In ru, this message translates to:
  /// **'Импортировать из файла'**
  String get backupImportFile;

  /// No description provided for @backupWebDav.
  ///
  /// In ru, this message translates to:
  /// **'WebDAV'**
  String get backupWebDav;

  /// No description provided for @backupUpload.
  ///
  /// In ru, this message translates to:
  /// **'Выгрузить'**
  String get backupUpload;

  /// No description provided for @backupDownload.
  ///
  /// In ru, this message translates to:
  /// **'Загрузить'**
  String get backupDownload;

  /// No description provided for @backupImportHint.
  ///
  /// In ru, this message translates to:
  /// **'Ссылка на плейлист (SoundCloud, YouTube Music, Яндекс Музыка, Spotify, ВКонтакте) или список треков «Исполнитель - Название» построчно'**
  String get backupImportHint;

  /// No description provided for @backupPlaylistImporting.
  ///
  /// In ru, this message translates to:
  /// **'Импорт треков: {done} из {total}…'**
  String backupPlaylistImporting(Object done, Object total);

  /// No description provided for @backupPlaylistDone.
  ///
  /// In ru, this message translates to:
  /// **'Плейлист «{name}» импортирован: {tracks}'**
  String backupPlaylistDone(String name, String tracks);

  /// No description provided for @backupPlaylistEmpty.
  ///
  /// In ru, this message translates to:
  /// **'Треки не найдены'**
  String get backupPlaylistEmpty;

  /// No description provided for @backupPlaylistCaptcha.
  ///
  /// In ru, this message translates to:
  /// **'Яндекс Музыка запросила проверку «я не робот» или вход в аккаунт. Откройте публичную ссылку в браузере, попробуйте позже или вставьте список треков текстом.'**
  String get backupPlaylistCaptcha;

  /// No description provided for @backupPlaylistVkPrivate.
  ///
  /// In ru, this message translates to:
  /// **'ВКонтакте не отдал треки по ссылке: плейлист закрыт или нужен вход. Откройте ссылку в браузере или вставьте список треков текстом — «Исполнитель - Название» построчно.'**
  String get backupPlaylistVkPrivate;

  /// No description provided for @backupPlaylistProxy.
  ///
  /// In ru, this message translates to:
  /// **'Spotify недоступен с этого соединения. Включите прокси в настройках и повторите импорт.'**
  String get backupPlaylistProxy;

  /// No description provided for @backupJsonExport.
  ///
  /// In ru, this message translates to:
  /// **'Экспорт в JSON'**
  String get backupJsonExport;

  /// No description provided for @backupJsonImport.
  ///
  /// In ru, this message translates to:
  /// **'Импорт из JSON'**
  String get backupJsonImport;

  /// No description provided for @backupWebDavUrl.
  ///
  /// In ru, this message translates to:
  /// **'WebDAV URL'**
  String get backupWebDavUrl;

  /// No description provided for @backupUsername.
  ///
  /// In ru, this message translates to:
  /// **'Логин'**
  String get backupUsername;

  /// No description provided for @backupPassword.
  ///
  /// In ru, this message translates to:
  /// **'Пароль'**
  String get backupPassword;

  /// No description provided for @backupShowPassword.
  ///
  /// In ru, this message translates to:
  /// **'Показать пароль'**
  String get backupShowPassword;

  /// No description provided for @backupHidePassword.
  ///
  /// In ru, this message translates to:
  /// **'Скрыть пароль'**
  String get backupHidePassword;

  /// No description provided for @backupExportDone.
  ///
  /// In ru, this message translates to:
  /// **'Резервная копия сохранена: {path}'**
  String backupExportDone(Object path);

  /// No description provided for @backupImported.
  ///
  /// In ru, this message translates to:
  /// **'Профиль импортирован'**
  String get backupImported;

  /// No description provided for @backupUploaded.
  ///
  /// In ru, this message translates to:
  /// **'Выгружено'**
  String get backupUploaded;

  /// No description provided for @backupDownloaded.
  ///
  /// In ru, this message translates to:
  /// **'Загружено'**
  String get backupDownloaded;

  /// No description provided for @settingsCoverCacheCleared.
  ///
  /// In ru, this message translates to:
  /// **'Кэш очищен'**
  String get settingsCoverCacheCleared;

  /// No description provided for @settingsDiagnostics.
  ///
  /// In ru, this message translates to:
  /// **'Диагностика'**
  String get settingsDiagnostics;

  /// No description provided for @settingsDiagnosticsSoon.
  ///
  /// In ru, this message translates to:
  /// **'Доступность источников, прокси и логи'**
  String get settingsDiagnosticsSoon;

  /// No description provided for @diagRunAll.
  ///
  /// In ru, this message translates to:
  /// **'Проверить всё'**
  String get diagRunAll;

  /// No description provided for @diagCopyReport.
  ///
  /// In ru, this message translates to:
  /// **'Скопировать отчёт'**
  String get diagCopyReport;

  /// No description provided for @diagReportCopied.
  ///
  /// In ru, this message translates to:
  /// **'Отчёт скопирован'**
  String get diagReportCopied;

  /// No description provided for @diagAppInfo.
  ///
  /// In ru, this message translates to:
  /// **'Приложение'**
  String get diagAppInfo;

  /// No description provided for @diagLogs.
  ///
  /// In ru, this message translates to:
  /// **'Логи'**
  String get diagLogs;

  /// No description provided for @diagCopyLogPath.
  ///
  /// In ru, this message translates to:
  /// **'Скопировать путь'**
  String get diagCopyLogPath;

  /// No description provided for @diagLogPathCopied.
  ///
  /// In ru, this message translates to:
  /// **'Путь к логу скопирован'**
  String get diagLogPathCopied;

  /// No description provided for @diagShareLog.
  ///
  /// In ru, this message translates to:
  /// **'Поделиться логом'**
  String get diagShareLog;

  /// No description provided for @diagLogCopied.
  ///
  /// In ru, this message translates to:
  /// **'Лог скопирован в буфер обмена'**
  String get diagLogCopied;

  /// No description provided for @diagLogShareFailed.
  ///
  /// In ru, this message translates to:
  /// **'Не удалось прочитать лог'**
  String get diagLogShareFailed;

  /// No description provided for @diagSoundCloud.
  ///
  /// In ru, this message translates to:
  /// **'SoundCloud: поиск'**
  String get diagSoundCloud;

  /// No description provided for @diagSoundCloudAudio.
  ///
  /// In ru, this message translates to:
  /// **'SoundCloud: поток'**
  String get diagSoundCloudAudio;

  /// No description provided for @diagYoutubeMusic.
  ///
  /// In ru, this message translates to:
  /// **'YouTube Music (InnerTube)'**
  String get diagYoutubeMusic;

  /// No description provided for @diagYoutube.
  ///
  /// In ru, this message translates to:
  /// **'YouTube и зеркала'**
  String get diagYoutube;

  /// No description provided for @diagLrcLib.
  ///
  /// In ru, this message translates to:
  /// **'LrcLib: тексты'**
  String get diagLrcLib;

  /// No description provided for @diagGenius.
  ///
  /// In ru, this message translates to:
  /// **'Genius: тексты'**
  String get diagGenius;

  /// No description provided for @diagRecommendationSources.
  ///
  /// In ru, this message translates to:
  /// **'Приоритет подбора'**
  String get diagRecommendationSources;

  /// No description provided for @diagRusMp3.
  ///
  /// In ru, this message translates to:
  /// **'RusMp3 (hitmotop / muzofond)'**
  String get diagRusMp3;

  /// No description provided for @diagAdaptiveSources.
  ///
  /// In ru, this message translates to:
  /// **'Доступность источников и пинг'**
  String get diagAdaptiveSources;

  /// No description provided for @diagProxy.
  ///
  /// In ru, this message translates to:
  /// **'Прокси'**
  String get diagProxy;

  /// No description provided for @diagProxyCurrent.
  ///
  /// In ru, this message translates to:
  /// **'Сейчас: {label}'**
  String diagProxyCurrent(String label);

  /// No description provided for @diagProxyHttp.
  ///
  /// In ru, this message translates to:
  /// **'HTTP'**
  String get diagProxyHttp;

  /// No description provided for @diagProxySocks5.
  ///
  /// In ru, this message translates to:
  /// **'SOCKS5'**
  String get diagProxySocks5;

  /// No description provided for @diagProxyHost.
  ///
  /// In ru, this message translates to:
  /// **'Хост'**
  String get diagProxyHost;

  /// No description provided for @diagProxyPort.
  ///
  /// In ru, this message translates to:
  /// **'Порт'**
  String get diagProxyPort;

  /// No description provided for @diagProxyApply.
  ///
  /// In ru, this message translates to:
  /// **'Применить'**
  String get diagProxyApply;

  /// No description provided for @diagProxyOff.
  ///
  /// In ru, this message translates to:
  /// **'Без прокси'**
  String get diagProxyOff;

  /// No description provided for @mySpaceLaunch.
  ///
  /// In ru, this message translates to:
  /// **'Запустить My Space'**
  String get mySpaceLaunch;

  /// No description provided for @mySpacePause.
  ///
  /// In ru, this message translates to:
  /// **'Пауза'**
  String get mySpacePause;

  /// No description provided for @mySpaceTune.
  ///
  /// In ru, this message translates to:
  /// **'Настроить поток'**
  String get mySpaceTune;

  /// No description provided for @mySpaceQueue.
  ///
  /// In ru, this message translates to:
  /// **'Очередь потока'**
  String get mySpaceQueue;

  /// No description provided for @mySpaceQuickRecent.
  ///
  /// In ru, this message translates to:
  /// **'Последние треки'**
  String get mySpaceQuickRecent;

  /// No description provided for @mySpaceQuickPlaylists.
  ///
  /// In ru, this message translates to:
  /// **'Плейлисты'**
  String get mySpaceQuickPlaylists;

  /// No description provided for @mySpaceSad.
  ///
  /// In ru, this message translates to:
  /// **'Грустно'**
  String get mySpaceSad;

  /// No description provided for @mySpaceDrive.
  ///
  /// In ru, this message translates to:
  /// **'Драйв'**
  String get mySpaceDrive;

  /// No description provided for @mySpaceAny.
  ///
  /// In ru, this message translates to:
  /// **'Любое'**
  String get mySpaceAny;

  /// No description provided for @mySpaceVocal.
  ///
  /// In ru, this message translates to:
  /// **'С вокалом'**
  String get mySpaceVocal;

  /// No description provided for @mySpaceRemix.
  ///
  /// In ru, this message translates to:
  /// **'Ремиксы'**
  String get mySpaceRemix;

  /// No description provided for @mySpaceRu.
  ///
  /// In ru, this message translates to:
  /// **'Русский'**
  String get mySpaceRu;

  /// No description provided for @mySpaceForeign.
  ///
  /// In ru, this message translates to:
  /// **'Иностранный'**
  String get mySpaceForeign;

  /// No description provided for @mySpaceFavorites.
  ///
  /// In ru, this message translates to:
  /// **'Любимое'**
  String get mySpaceFavorites;

  /// No description provided for @mySpaceBalance.
  ///
  /// In ru, this message translates to:
  /// **'Баланс'**
  String get mySpaceBalance;

  /// No description provided for @mySpaceDiscover.
  ///
  /// In ru, this message translates to:
  /// **'Новое'**
  String get mySpaceDiscover;

  /// No description provided for @mySpaceFilterMood.
  ///
  /// In ru, this message translates to:
  /// **'Настроение'**
  String get mySpaceFilterMood;

  /// No description provided for @mySpaceFilterGenre.
  ///
  /// In ru, this message translates to:
  /// **'Жанр'**
  String get mySpaceFilterGenre;

  /// No description provided for @mySpaceFilterCharacter.
  ///
  /// In ru, this message translates to:
  /// **'Характер'**
  String get mySpaceFilterCharacter;

  /// No description provided for @mySpaceFilterLanguage.
  ///
  /// In ru, this message translates to:
  /// **'Язык'**
  String get mySpaceFilterLanguage;

  /// No description provided for @mySpaceFilterFamiliarity.
  ///
  /// In ru, this message translates to:
  /// **'Открытия'**
  String get mySpaceFilterFamiliarity;

  /// No description provided for @mySpaceReset.
  ///
  /// In ru, this message translates to:
  /// **'Сбросить'**
  String get mySpaceReset;

  /// No description provided for @mySpaceApply.
  ///
  /// In ru, this message translates to:
  /// **'Применить'**
  String get mySpaceApply;

  /// No description provided for @onboardingTitle.
  ///
  /// In ru, this message translates to:
  /// **'Выберите любимых исполнителей'**
  String get onboardingTitle;

  /// No description provided for @onboardingSubtitle.
  ///
  /// In ru, this message translates to:
  /// **'Мы настроим поток под ваш вкус с первой секунды.'**
  String get onboardingSubtitle;

  /// No description provided for @onboardingSearchHint.
  ///
  /// In ru, this message translates to:
  /// **'Найти исполнителя'**
  String get onboardingSearchHint;

  /// No description provided for @onboardingAddArtist.
  ///
  /// In ru, this message translates to:
  /// **'Добавить «{name}»'**
  String onboardingAddArtist(Object name);

  /// No description provided for @onboardingNothingFound.
  ///
  /// In ru, this message translates to:
  /// **'Ничего не найдено. Добавьте исполнителя вручную.'**
  String get onboardingNothingFound;

  /// No description provided for @onboardingSelectedCount.
  ///
  /// In ru, this message translates to:
  /// **'Выбрано: {count}'**
  String onboardingSelectedCount(Object count);

  /// No description provided for @onboardingStart.
  ///
  /// In ru, this message translates to:
  /// **'Начать слушать'**
  String get onboardingStart;

  /// No description provided for @onboardingSkip.
  ///
  /// In ru, this message translates to:
  /// **'Пропустить'**
  String get onboardingSkip;

  /// No description provided for @settingsFavoriteGenres.
  ///
  /// In ru, this message translates to:
  /// **'Любимые жанры'**
  String get settingsFavoriteGenres;

  /// No description provided for @settingsFavoriteArtists.
  ///
  /// In ru, this message translates to:
  /// **'Любимые исполнители'**
  String get settingsFavoriteArtists;

  /// No description provided for @lyricsCollapse.
  ///
  /// In ru, this message translates to:
  /// **'Свернуть'**
  String get lyricsCollapse;

  /// No description provided for @genrePop.
  ///
  /// In ru, this message translates to:
  /// **'Поп'**
  String get genrePop;

  /// No description provided for @genreRock.
  ///
  /// In ru, this message translates to:
  /// **'Рок'**
  String get genreRock;

  /// No description provided for @genreRap.
  ///
  /// In ru, this message translates to:
  /// **'Рэп / Хип-хоп'**
  String get genreRap;

  /// No description provided for @genreElectronic.
  ///
  /// In ru, this message translates to:
  /// **'Электроника'**
  String get genreElectronic;

  /// No description provided for @genrePhonk.
  ///
  /// In ru, this message translates to:
  /// **'Фонк'**
  String get genrePhonk;

  /// No description provided for @genreIndie.
  ///
  /// In ru, this message translates to:
  /// **'Инди'**
  String get genreIndie;

  /// No description provided for @genreMetal.
  ///
  /// In ru, this message translates to:
  /// **'Метал'**
  String get genreMetal;

  /// No description provided for @genreLofi.
  ///
  /// In ru, this message translates to:
  /// **'Лоу-фай'**
  String get genreLofi;

  /// No description provided for @genreClassical.
  ///
  /// In ru, this message translates to:
  /// **'Классика / Саундтреки'**
  String get genreClassical;

  /// No description provided for @genreRnb.
  ///
  /// In ru, this message translates to:
  /// **'R&B'**
  String get genreRnb;

  /// No description provided for @plCreate.
  ///
  /// In ru, this message translates to:
  /// **'Создать плейлист'**
  String get plCreate;

  /// No description provided for @plAddTo.
  ///
  /// In ru, this message translates to:
  /// **'Добавить в плейлист'**
  String get plAddTo;

  /// No description provided for @plNewTitle.
  ///
  /// In ru, this message translates to:
  /// **'Новый плейлист'**
  String get plNewTitle;

  /// No description provided for @plNameHint.
  ///
  /// In ru, this message translates to:
  /// **'Название плейлиста'**
  String get plNameHint;

  /// No description provided for @plRename.
  ///
  /// In ru, this message translates to:
  /// **'Переименовать плейлист'**
  String get plRename;

  /// No description provided for @plDelete.
  ///
  /// In ru, this message translates to:
  /// **'Удалить плейлист'**
  String get plDelete;

  /// No description provided for @plListenAll.
  ///
  /// In ru, this message translates to:
  /// **'Слушать всё'**
  String get plListenAll;

  /// No description provided for @plEmpty.
  ///
  /// In ru, this message translates to:
  /// **'Плейлисты пока пусты'**
  String get plEmpty;

  /// No description provided for @plTracks.
  ///
  /// In ru, this message translates to:
  /// **'{count, plural, one{{count} трек} few{{count} трека} many{{count} треков} other{{count} треков}}'**
  String plTracks(int count);

  /// No description provided for @sidebarCollapse.
  ///
  /// In ru, this message translates to:
  /// **'Свернуть'**
  String get sidebarCollapse;

  /// No description provided for @sidebarExpand.
  ///
  /// In ru, this message translates to:
  /// **'Развернуть'**
  String get sidebarExpand;

  /// No description provided for @settingsMobileDataSaver.
  ///
  /// In ru, this message translates to:
  /// **'Экономия мобильного трафика'**
  String get settingsMobileDataSaver;

  /// No description provided for @settingsMobileDataSaverSubtitle.
  ///
  /// In ru, this message translates to:
  /// **'Понижать битрейт звука на треках от 10 минут'**
  String get settingsMobileDataSaverSubtitle;

  /// No description provided for @plCreateAction.
  ///
  /// In ru, this message translates to:
  /// **'Создать'**
  String get plCreateAction;

  /// No description provided for @plDeleteAction.
  ///
  /// In ru, this message translates to:
  /// **'Удалить'**
  String get plDeleteAction;

  /// No description provided for @plCancel.
  ///
  /// In ru, this message translates to:
  /// **'Отмена'**
  String get plCancel;

  /// No description provided for @plAddedTo.
  ///
  /// In ru, this message translates to:
  /// **'Добавлено в плейлист «{name}»'**
  String plAddedTo(String name);

  /// No description provided for @plAlreadyIn.
  ///
  /// In ru, this message translates to:
  /// **'Трек уже есть в плейлисте «{name}»'**
  String plAlreadyIn(String name);

  /// No description provided for @plRemovedFrom.
  ///
  /// In ru, this message translates to:
  /// **'Удалено из плейлиста «{name}»'**
  String plRemovedFrom(String name);

  /// No description provided for @plUpdateFailed.
  ///
  /// In ru, this message translates to:
  /// **'Не удалось обновить плейлист'**
  String get plUpdateFailed;

  /// No description provided for @plPinHome.
  ///
  /// In ru, this message translates to:
  /// **'Закрепить плейлист'**
  String get plPinHome;

  /// No description provided for @plPin.
  ///
  /// In ru, this message translates to:
  /// **'Закрепить на главном экране'**
  String get plPin;

  /// No description provided for @plUnpin.
  ///
  /// In ru, this message translates to:
  /// **'Открепить от главного экрана'**
  String get plUnpin;

  /// No description provided for @plPinLimit.
  ///
  /// In ru, this message translates to:
  /// **'Можно закрепить максимум 3 плейлиста'**
  String get plPinLimit;

  /// No description provided for @plPinDialogTitle.
  ///
  /// In ru, this message translates to:
  /// **'Закрепить плейлист'**
  String get plPinDialogTitle;

  /// No description provided for @plNoPlaylistsToPin.
  ///
  /// In ru, this message translates to:
  /// **'Пока нет плейлистов для закрепления'**
  String get plNoPlaylistsToPin;

  /// No description provided for @plGoLibrary.
  ///
  /// In ru, this message translates to:
  /// **'Открыть медиатеку'**
  String get plGoLibrary;

  /// No description provided for @plChangeCover.
  ///
  /// In ru, this message translates to:
  /// **'Изменить обложку'**
  String get plChangeCover;

  /// No description provided for @plResetCover.
  ///
  /// In ru, this message translates to:
  /// **'Сбросить обложку'**
  String get plResetCover;

  /// No description provided for @plCoverFailed.
  ///
  /// In ru, this message translates to:
  /// **'Не удалось изменить обложку'**
  String get plCoverFailed;

  /// No description provided for @artistWave.
  ///
  /// In ru, this message translates to:
  /// **'Запустить поток по артисту'**
  String get artistWave;

  /// No description provided for @artistPopular.
  ///
  /// In ru, this message translates to:
  /// **'Популярные треки'**
  String get artistPopular;

  /// No description provided for @artistReleases.
  ///
  /// In ru, this message translates to:
  /// **'Релизы и альбомы'**
  String get artistReleases;

  /// No description provided for @artistEmpty.
  ///
  /// In ru, this message translates to:
  /// **'Не удалось загрузить данные артиста'**
  String get artistEmpty;

  /// No description provided for @artistTracksEmpty.
  ///
  /// In ru, this message translates to:
  /// **'Треки не найдены'**
  String get artistTracksEmpty;

  /// No description provided for @artistOpenAlbum.
  ///
  /// In ru, this message translates to:
  /// **'Открыть альбом'**
  String get artistOpenAlbum;

  /// No description provided for @artistSubtitle.
  ///
  /// In ru, this message translates to:
  /// **'Исполнитель'**
  String get artistSubtitle;

  /// No description provided for @artistShuffle.
  ///
  /// In ru, this message translates to:
  /// **'Перемешать'**
  String get artistShuffle;

  /// No description provided for @artistLoading.
  ///
  /// In ru, this message translates to:
  /// **'Загружаем артиста…'**
  String get artistLoading;

  /// No description provided for @artistNoData.
  ///
  /// In ru, this message translates to:
  /// **'У артиста пока нет треков и релизов'**
  String get artistNoData;

  /// No description provided for @artistAlbums.
  ///
  /// In ru, this message translates to:
  /// **'Альбомы'**
  String get artistAlbums;

  /// No description provided for @artistSingles.
  ///
  /// In ru, this message translates to:
  /// **'Синглы и EP'**
  String get artistSingles;

  /// No description provided for @artistShowAll.
  ///
  /// In ru, this message translates to:
  /// **'Показать все'**
  String get artistShowAll;

  /// No description provided for @artistShowLess.
  ///
  /// In ru, this message translates to:
  /// **'Свернуть'**
  String get artistShowLess;

  /// No description provided for @artistLike.
  ///
  /// In ru, this message translates to:
  /// **'Нравится'**
  String get artistLike;

  /// No description provided for @artistLiked.
  ///
  /// In ru, this message translates to:
  /// **'В лайках'**
  String get artistLiked;

  /// No description provided for @artistDislike.
  ///
  /// In ru, this message translates to:
  /// **'Дизлайк артисту'**
  String get artistDislike;

  /// No description provided for @artistUndislike.
  ///
  /// In ru, this message translates to:
  /// **'Убрать дизлайк'**
  String get artistUndislike;

  /// No description provided for @settingsPreferences.
  ///
  /// In ru, this message translates to:
  /// **'Предпочтения'**
  String get settingsPreferences;

  /// No description provided for @settingsLikedArtists.
  ///
  /// In ru, this message translates to:
  /// **'Лайкнутые артисты'**
  String get settingsLikedArtists;

  /// No description provided for @settingsDislikes.
  ///
  /// In ru, this message translates to:
  /// **'Дизлайки'**
  String get settingsDislikes;

  /// No description provided for @settingsDislikedTracks.
  ///
  /// In ru, this message translates to:
  /// **'Дизлайкнутые треки'**
  String get settingsDislikedTracks;

  /// No description provided for @settingsDislikedArtists.
  ///
  /// In ru, this message translates to:
  /// **'Дизлайкнутые артисты'**
  String get settingsDislikedArtists;

  /// No description provided for @settingsNoLikedArtists.
  ///
  /// In ru, this message translates to:
  /// **'Пока нет лайкнутых артистов'**
  String get settingsNoLikedArtists;

  /// No description provided for @settingsNoDislikes.
  ///
  /// In ru, this message translates to:
  /// **'Дизлайков пока нет'**
  String get settingsNoDislikes;

  /// No description provided for @settingsRemove.
  ///
  /// In ru, this message translates to:
  /// **'Убрать'**
  String get settingsRemove;

  /// No description provided for @settingsMinimizeToTray.
  ///
  /// In ru, this message translates to:
  /// **'Сворачивать в системный трей при закрытии'**
  String get settingsMinimizeToTray;

  /// No description provided for @settingsMinimizeToTraySubtitle.
  ///
  /// In ru, this message translates to:
  /// **'Закрытие окна прячет SpaceSound в трей, музыка продолжает играть'**
  String get settingsMinimizeToTraySubtitle;

  /// No description provided for @trayOpen.
  ///
  /// In ru, this message translates to:
  /// **'Открыть SpaceSound'**
  String get trayOpen;

  /// No description provided for @trayPlayPause.
  ///
  /// In ru, this message translates to:
  /// **'Играть / Пауза'**
  String get trayPlayPause;

  /// No description provided for @trayNext.
  ///
  /// In ru, this message translates to:
  /// **'Следующий трек'**
  String get trayNext;

  /// No description provided for @trayQuit.
  ///
  /// In ru, this message translates to:
  /// **'Выход'**
  String get trayQuit;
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
