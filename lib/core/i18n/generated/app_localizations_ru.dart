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
  String get navMySpace => 'My Space';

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
      'Лайкните трек или включите музыку — подборка соберётся сама.';

  @override
  String get mySpaceLoadMore => 'Загрузить ещё';

  @override
  String get mySpaceEnd => 'Больше новых треков нет';

  @override
  String get moodAny => 'Обычное';

  @override
  String get moodCalm => 'Спокойно';

  @override
  String get moodEnergy => 'Энергия';

  @override
  String get moodFocus => 'Фокус';

  @override
  String get moodNight => 'Ночь';

  @override
  String get moodSleep => 'Для сна';

  @override
  String get playerError => 'Не удалось включить этот трек';

  @override
  String get playerNoConnection =>
      'Нет подключения к сети. Воспроизведение поставлено на паузу.';

  @override
  String get lyricsTitle => 'Текст';

  @override
  String get lyricsNotFound => 'Текста нет';

  @override
  String get lyricsVariantNext => 'Другой вариант текста';

  @override
  String get searchHint => 'Трек, артист или альбом';

  @override
  String get searchNothing => 'Ничего не найдено';

  @override
  String get searchNothingHint => 'Проверьте сеть на экране диагностики.';

  @override
  String get searchPreview => 'отрывок';

  @override
  String get searchRetry => 'Повторить';

  @override
  String get searchFilterAll => 'Все';

  @override
  String get searchFilterTracks => 'Треки';

  @override
  String get searchFilterArtists => 'Артисты';

  @override
  String get searchFilterAlbums => 'Альбомы';

  @override
  String get playerNowPlaying => 'Сейчас играет';

  @override
  String get playerPlay => 'Играть';

  @override
  String get playerPause => 'Пауза';

  @override
  String get playerNext => 'Следующий';

  @override
  String get playerPrevious => 'Предыдущий';

  @override
  String get playerAddToQueue => 'В очередь';

  @override
  String get playerLike => 'В избранное';

  @override
  String get playerUnlike => 'Убрать из избранного';

  @override
  String get playerDislike => 'Дизлайк';

  @override
  String get playerUndislike => 'Убрать дизлайк';

  @override
  String get playerMinimize => 'Свернуть';

  @override
  String get queueTitle => 'Очередь';

  @override
  String get queueEmptyTitle => 'Очередь пуста';

  @override
  String get queueEmptyBody => 'Добавьте треки кнопкой «В очередь».';

  @override
  String get queueRemove => 'Убрать';

  @override
  String get queueClear => 'Очистить очередь';

  @override
  String get searchEmptyTitle => 'Введите запрос';

  @override
  String get searchEmptyBody => 'Введите минимум два символа.';

  @override
  String get libraryEmptyTitle => 'Нет сохранённой музыки';

  @override
  String get libraryEmptyBody => 'Лайки и история появятся позже.';

  @override
  String get settingsGeneral => 'Общие';

  @override
  String get settingsAppearance => 'Внешний вид';

  @override
  String get settingsStorage => 'Хранилище';

  @override
  String get settingsOled => 'OLED-чёрный';

  @override
  String get settingsOledSubtitle => 'Чистый чёрный фон вместо тёмно-синего';

  @override
  String get settingsLanguage => 'Язык';

  @override
  String get languageSystem => 'Система';

  @override
  String get languageRu => 'Русский';

  @override
  String get languageEn => 'English';

  @override
  String get settingsUiScale => 'Масштаб интерфейса';

  @override
  String get uiScaleAuto => 'Авто';

  @override
  String get uiScale100 => '100%';

  @override
  String get uiScale115 => '115%';

  @override
  String get uiScale130 => '130%';

  @override
  String get libraryLikes => 'Мне нравится';

  @override
  String get libraryHistory => 'История';

  @override
  String get settingsSource => 'Источник музыки';

  @override
  String get settingsSourceAuto => 'Авто';

  @override
  String get settingsSourceSoon => 'SoundCloud + резервные маршруты';

  @override
  String get settingsCovers => 'Обложки';

  @override
  String get settingsCoverCache => 'Кэш обложек, МБ';

  @override
  String get settingsMegabytesShort => 'МБ';

  @override
  String get settingsClearCoverCache => 'Очистить кэш обложек';

  @override
  String get backupTitle => 'Импорт и резервная копия';

  @override
  String get backupImportPlaylist => 'Импорт плейлиста';

  @override
  String get backupImport => 'Импорт';

  @override
  String get backupExport => 'Экспорт профиля';

  @override
  String get backupExportButton => 'Экспортировать';

  @override
  String get backupImportFile => 'Импортировать из файла';

  @override
  String get backupWebDav => 'WebDAV';

  @override
  String get backupUpload => 'Выгрузить';

  @override
  String get backupDownload => 'Загрузить';

  @override
  String get backupImportHint =>
      'Ссылка на плейлист (SoundCloud, YouTube Music, Яндекс Музыка, Spotify, ВКонтакте) или список треков «Исполнитель - Название» построчно';

  @override
  String backupPlaylistImporting(Object done, Object total) {
    return 'Импорт треков: $done из $total…';
  }

  @override
  String backupPlaylistDone(String name, String tracks) {
    return 'Плейлист «$name» импортирован: $tracks';
  }

  @override
  String get backupPlaylistEmpty => 'Треки не найдены';

  @override
  String get backupPlaylistCaptcha =>
      'Яндекс Музыка запросила проверку «я не робот» или вход в аккаунт. Откройте публичную ссылку в браузере, попробуйте позже или вставьте список треков текстом.';

  @override
  String get backupPlaylistVkPrivate =>
      'ВКонтакте не отдал треки по ссылке: плейлист закрыт или нужен вход. Откройте ссылку в браузере или вставьте список треков текстом — «Исполнитель - Название» построчно.';

  @override
  String get backupPlaylistProxy =>
      'Spotify недоступен с этого соединения. Включите прокси в настройках и повторите импорт.';

  @override
  String get backupJsonExport => 'Экспорт в JSON';

  @override
  String get backupJsonImport => 'Импорт из JSON';

  @override
  String get backupWebDavUrl => 'WebDAV URL';

  @override
  String get backupUsername => 'Логин';

  @override
  String get backupPassword => 'Пароль';

  @override
  String get backupShowPassword => 'Показать пароль';

  @override
  String get backupHidePassword => 'Скрыть пароль';

  @override
  String backupExportDone(Object path) {
    return 'Резервная копия сохранена: $path';
  }

  @override
  String get backupImported => 'Профиль импортирован';

  @override
  String get backupUploaded => 'Выгружено';

  @override
  String get backupDownloaded => 'Загружено';

  @override
  String get settingsCoverCacheCleared => 'Кэш очищен';

  @override
  String get settingsDiagnostics => 'Диагностика';

  @override
  String get settingsDiagnosticsSoon => 'Доступность источников, прокси и логи';

  @override
  String get diagRunAll => 'Проверить всё';

  @override
  String get diagCopyReport => 'Скопировать отчёт';

  @override
  String get diagReportCopied => 'Отчёт скопирован';

  @override
  String get diagAppInfo => 'Приложение';

  @override
  String get diagLogs => 'Логи';

  @override
  String get diagCopyLogPath => 'Скопировать путь';

  @override
  String get diagLogPathCopied => 'Путь к логу скопирован';

  @override
  String get diagShareLog => 'Поделиться логом';

  @override
  String get diagLogCopied => 'Лог скопирован в буфер обмена';

  @override
  String get diagLogShareFailed => 'Не удалось прочитать лог';

  @override
  String get diagSoundCloud => 'SoundCloud: поиск';

  @override
  String get diagSoundCloudAudio => 'SoundCloud: поток';

  @override
  String get diagYoutubeMusic => 'YouTube Music (InnerTube)';

  @override
  String get diagYoutube => 'YouTube и зеркала';

  @override
  String get diagLrcLib => 'LrcLib: тексты';

  @override
  String get diagGenius => 'Genius: тексты';

  @override
  String get diagRecommendationSources => 'Приоритет подбора';

  @override
  String get diagRusMp3 => 'RusMp3 (hitmotop / muzofond)';

  @override
  String get diagAdaptiveSources => 'Доступность источников и пинг';

  @override
  String get diagProxy => 'Прокси';

  @override
  String diagProxyCurrent(String label) {
    return 'Сейчас: $label';
  }

  @override
  String get diagProxyHttp => 'HTTP';

  @override
  String get diagProxySocks5 => 'SOCKS5';

  @override
  String get diagProxyHost => 'Хост';

  @override
  String get diagProxyPort => 'Порт';

  @override
  String get diagProxyApply => 'Применить';

  @override
  String get diagProxyOff => 'Без прокси';

  @override
  String get mySpaceLaunch => 'Запустить My Space';

  @override
  String get mySpacePause => 'Пауза';

  @override
  String get mySpaceTune => 'Настроить поток';

  @override
  String get mySpaceQueue => 'Очередь потока';

  @override
  String get mySpaceQuickRecent => 'Последние треки';

  @override
  String get mySpaceQuickPlaylists => 'Плейлисты';

  @override
  String get mySpaceSad => 'Грустно';

  @override
  String get mySpaceDrive => 'Драйв';

  @override
  String get mySpaceAny => 'Любое';

  @override
  String get mySpaceVocal => 'С вокалом';

  @override
  String get mySpaceRemix => 'Ремиксы';

  @override
  String get mySpaceRu => 'Русский';

  @override
  String get mySpaceForeign => 'Иностранный';

  @override
  String get mySpaceFavorites => 'Любимое';

  @override
  String get mySpaceBalance => 'Баланс';

  @override
  String get mySpaceDiscover => 'Новое';

  @override
  String get mySpaceFilterMood => 'Настроение';

  @override
  String get mySpaceFilterGenre => 'Жанр';

  @override
  String get mySpaceFilterCharacter => 'Характер';

  @override
  String get mySpaceFilterLanguage => 'Язык';

  @override
  String get mySpaceFilterFamiliarity => 'Открытия';

  @override
  String get mySpaceReset => 'Сбросить';

  @override
  String get mySpaceApply => 'Применить';

  @override
  String get onboardingTitle => 'Выберите любимых исполнителей';

  @override
  String get onboardingSubtitle =>
      'Мы настроим поток под ваш вкус с первой секунды.';

  @override
  String get onboardingSearchHint => 'Найти исполнителя';

  @override
  String onboardingAddArtist(Object name) {
    return 'Добавить «$name»';
  }

  @override
  String get onboardingNothingFound =>
      'Ничего не найдено. Добавьте исполнителя вручную.';

  @override
  String onboardingSelectedCount(Object count) {
    return 'Выбрано: $count';
  }

  @override
  String get onboardingStart => 'Начать слушать';

  @override
  String get onboardingSkip => 'Пропустить';

  @override
  String get settingsFavoriteGenres => 'Любимые жанры';

  @override
  String get settingsFavoriteArtists => 'Любимые исполнители';

  @override
  String get lyricsCollapse => 'Свернуть';

  @override
  String get genrePop => 'Поп';

  @override
  String get genreRock => 'Рок';

  @override
  String get genreRap => 'Рэп / Хип-хоп';

  @override
  String get genreElectronic => 'Электроника';

  @override
  String get genrePhonk => 'Фонк';

  @override
  String get genreIndie => 'Инди';

  @override
  String get genreMetal => 'Метал';

  @override
  String get genreLofi => 'Лоу-фай';

  @override
  String get genreClassical => 'Классика / Саундтреки';

  @override
  String get genreRnb => 'R&B';

  @override
  String get plCreate => 'Создать плейлист';

  @override
  String get plAddTo => 'Добавить в плейлист';

  @override
  String get plNewTitle => 'Новый плейлист';

  @override
  String get plNameHint => 'Название плейлиста';

  @override
  String get plRename => 'Переименовать плейлист';

  @override
  String get plDelete => 'Удалить плейлист';

  @override
  String get plListenAll => 'Слушать всё';

  @override
  String get plEmpty => 'Плейлисты пока пусты';

  @override
  String plTracks(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count треков',
      many: '$count треков',
      few: '$count трека',
      one: '$count трек',
    );
    return '$_temp0';
  }

  @override
  String get sidebarCollapse => 'Свернуть';

  @override
  String get sidebarExpand => 'Развернуть';

  @override
  String get settingsMobileDataSaver => 'Экономия мобильного трафика';

  @override
  String get settingsMobileDataSaverSubtitle =>
      'Понижать битрейт звука на треках от 10 минут';

  @override
  String get plCreateAction => 'Создать';

  @override
  String get plDeleteAction => 'Удалить';

  @override
  String get plCancel => 'Отмена';

  @override
  String plAddedTo(String name) {
    return 'Добавлено в плейлист «$name»';
  }

  @override
  String plAlreadyIn(String name) {
    return 'Трек уже есть в плейлисте «$name»';
  }

  @override
  String plRemovedFrom(String name) {
    return 'Удалено из плейлиста «$name»';
  }

  @override
  String get plUpdateFailed => 'Не удалось обновить плейлист';

  @override
  String get plPinHome => 'Закрепить плейлист';

  @override
  String get plPin => 'Закрепить на главном экране';

  @override
  String get plUnpin => 'Открепить от главного экрана';

  @override
  String get plPinLimit => 'Можно закрепить максимум 3 плейлиста';

  @override
  String get plPinDialogTitle => 'Закрепить плейлист';

  @override
  String get plNoPlaylistsToPin => 'Пока нет плейлистов для закрепления';

  @override
  String get plGoLibrary => 'Открыть медиатеку';

  @override
  String get plChangeCover => 'Изменить обложку';

  @override
  String get plResetCover => 'Сбросить обложку';

  @override
  String get plCoverFailed => 'Не удалось изменить обложку';

  @override
  String get artistWave => 'Запустить поток по артисту';

  @override
  String get artistPopular => 'Популярные треки';

  @override
  String get artistReleases => 'Релизы и альбомы';

  @override
  String get artistEmpty => 'Не удалось загрузить данные артиста';

  @override
  String get artistTracksEmpty => 'Треки не найдены';

  @override
  String get artistOpenAlbum => 'Открыть альбом';

  @override
  String get artistSubtitle => 'Исполнитель';

  @override
  String get artistShuffle => 'Перемешать';

  @override
  String get artistLoading => 'Загружаем артиста…';

  @override
  String get artistNoData => 'У артиста пока нет треков и релизов';

  @override
  String get artistAlbums => 'Альбомы';

  @override
  String get artistSingles => 'Синглы и EP';

  @override
  String get artistShowAll => 'Показать все';

  @override
  String get artistShowLess => 'Свернуть';

  @override
  String get artistLike => 'Нравится';

  @override
  String get artistLiked => 'В лайках';

  @override
  String get artistDislike => 'Дизлайк артисту';

  @override
  String get artistUndislike => 'Убрать дизлайк';

  @override
  String get settingsPreferences => 'Предпочтения';

  @override
  String get settingsLikedArtists => 'Лайкнутые артисты';

  @override
  String get settingsDislikes => 'Дизлайки';

  @override
  String get settingsDislikedTracks => 'Дизлайкнутые треки';

  @override
  String get settingsDislikedArtists => 'Дизлайкнутые артисты';

  @override
  String get settingsNoLikedArtists => 'Пока нет лайкнутых артистов';

  @override
  String get settingsNoDislikes => 'Дизлайков пока нет';

  @override
  String get settingsRemove => 'Убрать';

  @override
  String get settingsMinimizeToTray =>
      'Сворачивать в системный трей при закрытии';

  @override
  String get settingsMinimizeToTraySubtitle =>
      'Закрытие окна прячет SpaceSound в трей, музыка продолжает играть';

  @override
  String get trayOpen => 'Открыть SpaceSound';

  @override
  String get trayPlayPause => 'Играть / Пауза';

  @override
  String get trayNext => 'Следующий трек';

  @override
  String get trayQuit => 'Выход';
}
