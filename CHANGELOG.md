# Changelog

Все заметные изменения проекта. Формат — [Keep a Changelog](https://keepachangelog.com/ru/1.1.0/),
версии — [SemVer](https://semver.org/lang/ru/).

## [1.6.3] - 2026-12-17

### Added

- Экран артистов: поиск артистов, открытие страницы артиста с треками,
  релазами и альбомами/синглами; ссылка на артиста в треке открывает
  страницу артиста.
- Поиск релазов артиста в iTunes Search и Deezer параллельно (`Future.wait`),
  дедуп по нормализованному названию; таймаут поднят с 4 с до 10 с.
- Экраны альбомов и EP: треки определяются по совпадению альбома; если
  совпадений нет, берутся все треки артиста.
- Стабильные `TapGestureRecognizer` в `ArtistLink`: распознаватели
  создаются один раз на список артистов и переиспользуются при
  пересборах.
- Taste store: долгоживущие веса для артистов и тегов (лайки, дизлайки,
  ыполнения), сохраняемые в SharedPreferences.
- Track fingerprint: сравнение треков по нормализованному названию и
  исполнителю с удалением служебных слов (премьера, клип, ремикс и т.п.).
- Listen tracker: оценка прослушивания по реальному времени (skip до
  15 с или 10%, ~25% — мягкий негатив, ~50% — нейтрально, 70%+ —
  завершение).
- Окно Windows: собственная титульная панель (`WindowTitleBar`) с
  drag-зоной и кнопками; медиа-горячие клавиши (Space, стрелки, буквы)
  не срабатывают при вводе в текстовое поле.
- Автоперезагрузка зеркал: фоновая проверка списка зеркал, стабилизация
  при 3+ живых зеркалах.
- Плейлист: импорт обложки файла (копирование в `playlist_covers`).
- Workflow `update-mirrors.yml`, скрипт `scripts/update_mirrors.py`, шрифты Manrope (Variable) и OFL.txt.
- Много новых тестов: artist_screen, artwork_url, audius_client,
  desktop_redesign, dislike, hls_proxy, hotkeys, listen_tracker,
  lrclib_client, mini_player_scrub, mirror_repository, my_space_reactive,
  playlist_button, playlist_pin_cover, recommendation_pipeline,
  release_metadata_cache, track_fingerprint, volume_persistence.

### Changed

- Версия приложения `1.6.3+1`.
- README: варианты написания для поиска, английское резюме сразу после
  русского описания, обновлённый список возможностей, ссылка на
  GitHub Releases и заглушки скриншотов в `docs/screenshots/`.
- Workflow релиза: Android-файл прикрепляется к релизу как
  `SpaceSound-Android.apk`; включены `generate_release_notes: true`.

### Fixed

- Одиночный клик по имени артиста в мини-плеере открывает страницу
  артиста, даже когда прогресс-бар продолжает тик.
- Релизы и альбомы больше не обрезаются по таймауту 4 с (таймаут 10 с).
- Треки внутри открытого альбома/EP загружаются корректно.

## [1.6.2] - 2026-12-16

### Added

- Фоновая предзагрузка следующего трека очереди: после старта текущего
  звука плеер заранее резолвит и готовит поток для следующего трека, а при
  переключении забирает готовый результат из кэша без ожидания.
- Подробные тайминги старта в логах (уровень INFO): выбор трека, каждый
  источник резолва, поиск и резолв SoundCloud, склейка HLS, открытие в
  `media_kit` и момент фактического начала воспроизведения (`playing`).

### Changed

- Ускорен старт треков: после быстрого отказа прямого YouTube медленные
  зеркала Piped/Invidious и SoundCloud-фолбэк запускаются параллельно, и
  побеждает первый рабочий поток. Раньше 4-секундное ожидание Invidious
  задерживало резерв SoundCloud.
- Склейка HLS в `HlsProxy` загружает больше сегментов одновременно; готовый
  локальный файл переиспользуется из кэша.
- My Space: анти-флуд артистов (не чаще одного трека артиста на окно из
  нескольких треков и без повторов подряд) и русский приоритет на старте
  волны для русскоязычного интерфейса.
- Отсев подкастов, эпизодов шоу, интервью, обзоров, реакций, стримов и
  скетчей в поиске/радио YouTube Music и в скоринге My Space; официальные
  треки (`MUSIC_VIDEO_TYPE_ATV`, категория `Songs`) получают приоритет.

### Fixed

- Фолбэк потоков на SoundCloud: полная цепочка YouTube -> зеркала ->
  SoundCloud-матч с отдельными таймаутами, варианты поискового запроса при
  дубле артиста в названии, корректные `Referer`/`Range` в `StreamProbe` и
  заголовки SoundCloud в аудиодвижке; трек больше не пропускается, пока есть
  рабочий поток.
- Мгновенная синхронизация караоке при перемотке ползунком: позиция и
  `seekSerial` публикуются сразу, не дожидаясь ответа движка.
- Кнопка «Сбросить» в My Space всегда видна при активных фильтрах и надёжно
  перезапускает волну при быстрых нажатиях.

## [1.6.1] - 2026-12-15

### Fixed

- GitHub Release снова получает все четыре файла. Windows-артефакт терял
  `SpaceSound-Setup.exe`, потому что `upload-artifact` сохранял путь
  `build/windows/installer/SpaceSound-Setup.exe` внутри архива, а релиз искал
  файл в корне `release-files`. iOS-архив не загружался: `.ipa` собирался в
  `build/ios/`, а шаг загрузки смотрел в корень репозитория, и
  `upload-artifact` молча завершался с предупреждением. Теперь файлы
  складываются в `dist/` (Windows) и корень (iOS), у загрузки стоит
  `if-no-files-found: error`, а у `action-gh-release` —
  `fail_on_unmatched_files: true` с предварительной проверкой всех четырёх имён.
- Диагностика показывает реальные проверки YouTube Music (InnerTube) и Genius
  и выводит приоритет источников подбора в карточке и копируемом отчёте.
- «Холодный старт» волны без лайков: чарты YouTube Music для региона RU, затем
  глобальные ZZ и домашняя подборка.
- Слабопопулярные треки (меньше 1 000 прослушиваний) отбрасываются.
- Настроение по умолчанию — нейтральное «Обычное»; волна больше не штрафует
  трек за отсутствие mood-слов и не уходит в chill/piano/ambient/lofi.
- Русский фильтр узнаёт русскоязычных артистов с латинскими именами и русский
  контекст запроса, не пропуская иероглифы и иностранную попсу.
- Баланс «Знакомое» держит не меньше 60% taste-запросов вокруг лайкнутых
  артистов; инструментальные лайки снижают приоритет треков без вокала.
- Потоки резолвятся с короткими таймаутами (2,5 с на источник) и автопереходом
  к следующему источнику; загрузка в плеер ограничена 3 секундами, мёртвый
  поток автоматически пропускается.
- Мгновенное создание плейлиста в медиатеке: новый плейлист сразу появляется в
  списке; удаление подтверждается кнопкой «Удалить».

## [1.6.0] - 2026-12-15

### Added

- Умный подбор треков: рекомендации строятся через YouTube Music (InnerTube)
  с резервом SoundCloud; «холодный старт» берёт чарты YouTube Music.
- Каскад текстов: синхронизированные LRC-тайминги имеют приоритет, обычный
  текст — следующий шаг, Genius — резервный источник.
- Фильтр популярности: треки с числом прослушиваний меньше 1 000 отбрасываются.
- Медиатека-плитка с пользовательскими плейлистами.
- Диагностика: проверки YouTube Music (InnerTube), Genius и приоритет
  источников подбора, в том числе в копируемом отчёте.
- Релизные артефакты: установщик Windows `SpaceSound-Setup.exe`, портативный
  `spacesound-windows.zip`, `app-release.apk` и `spacesound-ios.ipa`.

## [1.5.2] - 2026-12-14

### Added

- SoundCloud metadata is now read in full: `genre`, `tag_list`, `description`
  and `playback_count` go into `SourceTrack`. Genre and tags help the mood and
  favorite-genre score, so a quiet tag can beat an empty title.
- Hard wave gates in `passesWaveFilters`: duration 45 s–12 min (Focus up to
  20 min), quiet moods reject hardstyle, hardcore, gabber, trap, phonk, dubstep
  and metal by name, and remixes must name a remix, edit, sped up, slowed or
  nightcore version.
- A re-uploaded song is penalised by its normalized title and stops after two
  copies. `isCompilation` no longer treats every remix as a DJ mix.
- Favorites keeps only liked and recent artists. Discover drops them and uses
  broad mood queries. Balance keeps the 75/25 artist-to-genre plan.

### Changed

- The «Инструментал» character filter is removed from the UI and localization.
  SoundCloud metadata cannot tell an instrumental from a quiet vocal track, and
  the live run returned hardstyle instead of instrumentals. The remaining
  choices are «Любое», «С вокалом» and «Ремиксы».
- Russian language queries are added even when the library has likes; otherwise
  an English mood query returned a page with no Cyrillic and the hard gate left
  the wave empty.

### Fixed

- Provider cycle `MySpaceController ↔ PlaybackController` on a like. The queue
  watcher moved to `waveAutoRefillProvider`, so like and autoplay work again.
- A failed wave refill after a like no longer escapes as an unhandled network
  error; `refreshUpcoming` catches it.

[1.6.3]: https://github.com/Fasew01/SpaceSound-Player/releases/tag/v1.6.3
[1.6.2]: https://github.com/Fasew01/SpaceSound-Player/releases/tag/v1.6.2
[1.6.1]: https://github.com/Fasew01/SpaceSound-Player/releases/tag/v1.6.1
[1.6.0]: https://github.com/Fasew01/SpaceSound-Player/releases/tag/v1.6.0
[1.5.2]: https://github.com/Fasew01/SpaceSound-Player/releases/tag/v1.5.2

## [1.5.1] - 2026-12-14

### Added

- Жёсткий языковой фильтр My Space. «Русский» отбрасывает любой трек с
  иероглифами, каной или хангылем и требует кириллицу в названии или имени
  артиста (инструментал без вокала может иметь латинское название, но не
  иероглифы). «Иностранный» отбрасывает треки, где кириллицы больше, чем латиницы.
- Волна сама пополняет очередь: если впереди меньше 5 треков или очередь
  очищена, `MySpaceController` сразу загружает новые и добавляет их в конец.
  В «Очереди» появилась кнопка «Очистить очередь».

### Changed

- ПК-плеер стал полноэкранным без верхней шапки: размытый фон на весь экран,
  круглая полупрозрачная кнопка ⌄ в правом верхнем углу.
- Левая колонка ПК-плеера — крупная обложка 340×340 с мягкой тенью и hover-
  управлением (затемнение 220 мс, Shuffle/Prev/Play/Next/Repeat по центру,
  «Текст», «Очередь» и лайк в углах). Под обложкой остались только название,
  исполнитель и тонкий прогресс-бар без цифр времени.
- Правая колонка — крупный центрированный караоке-текст: активная строка 36 px
  (`w800`, белая), остальные 30 px (`w700`, белые 28%). Прокрутка идёт через
  `ScrollController.animateTo` (`easeInOutCubic`, 550 мс) и ставит активную
  строку на 42% высоты. Затухание шейдера только по краям (0.08/0.92).

### Fixed

- iOS-сборки больше не падают. `connectivity_plus` 7.x требует Xcode 26.1.1
  и обращается к `NWPath.isUltraConstrained` (iOS 26). На раннере с iOS 18 SDK
  это ошибка компиляции. Зависимость возвращена на 6.1.0; раннер
  `macos-15-intel` работает, таймаут поднят до 60 минут.

[1.5.1]: https://github.com/Fasew01/SpaceSound-Player/releases/tag/v1.5.1

## [1.5.0] - 2026-12-14

### Added

- «Мне нравится»: обложки хранятся в SQLite (`artworkUrl`), для старых записей
  дозагружаются из SoundCloud и сохраняются. Нажатие на трек играет весь список
  лайков начиная с выбранного.
- Умный My Space: 75–80% поисковых запросов идут по лайкнутым артистам, их
  фитам, ремиксам и тому же настроению. Случайные общие теги больше не
  размывают волну.
- Скользящее окно очереди: все проигранные треки остаются позади, впереди
  поддерживаются 4–5 треков. Лайк во время волны сразу пересобирает следующие
  треки, текущий трек и история не меняются.
- Караоке на ПК в две колонки: слева обложка, название, прогресс и управление,
  справа крупный текст с затуханием краёв. Активная строка — 27 px на 35%
  высоты, колонка не прыгает при треке без текста.
- ПК-сайдбар 220 px с иконками и подписями, крупные шрифты, отступы и обложки
  во всех списках.

### Fixed

- Чипы в открытой шторке «Настроить волну» перекрашиваются сразу: содержимое
  обёрнуто в `Consumer`.
- Диагностика больше не показывает проверку YouTube, пока источник не подключён.
- Облачный `build-ios`: сборка падала не кодом, а отсутствием свободного
  arm64-раннера. Задача переведена на `macos-15-intel` с таймаутом 45 минут,
  чтобы `spacesound-ios.zip` снова собирался.

[1.5.0]: https://github.com/Fasew01/SpaceSound-Player/releases/tag/v1.5.0

## [1.4.1] - 2026-12-14

### Fixed

- Чипы в «Настроить волну» отвечают сразу: выбранный чип обновляется на том же
  кадре, а поиск и перезапуск волны идут в фоне с дебаунсом 250 мс.
- Диагностика «SoundCloud: поток»: для локального MP4 проверяется файл
  (`exists`, `length > 0`), поэтому горит зелёная галочка.

### Changed

- Мини-плеер плавно растёт и выезжает (420 мс, `easeOutCubic`), не дёргает
  экран; высота 76 px на десктопе и 68 px на телефоне, обложка 52×52.
- Экран My Space: кнопка Play/Pause в центре чёрной дыры, Prev/Next на орбите,
  дублирующий нижний ряд управления убран.
- Кольцо и чёрная дыра: размер 340×340 на ПК и 290×290 на телефоне, двойное
  свечение, яркие нити вихря и глубокая бездна.
- README описывает реальные возможности вместо старой заглушки.

[1.4.1]: https://github.com/Fasew01/SpaceSound-Player/releases/tag/v1.4.1

## [1.4.0] - 2026-12-14

### Fixed

- Звук на Windows: HLS SoundCloud склеивается в локальный MP4 через
  `HlsProxy.prepareProgressive`, progressive MP3 играется напрямую.
- Пауза, переключение треков и перемотка на Windows работают без зависаний.

### Changed

- Мгновенный запуск: база, настройки и прогрев SoundCloud — после первого кадра.
- Единые пружинные анимации интерфейса (`Motion`, `SpringTap`).
- Волна My Space запускается сама при смене любого фильтра и «Сбросить».

[1.4.0]: https://github.com/Fasew01/SpaceSound-Player/releases/tag/v1.4.0

## [Unreleased]

### Added

- Каркас проекта Flutter для Windows, Android и iOS.
- Структура `lib/` (feature-first), тема Material 3, маршрутизация go_router.
- Riverpod без кодогенерации провайдеров.
- Логгер с ротацией файлов и очисткой чувствительных полей.
- Локализация ru/en через ARB (`flutter gen-l10n`).
- Служебные документы, лицензия GPLv3, политики приватности и безопасности.
- Минимальный CI: формат, анализатор, тесты.

[Unreleased]: https://github.com/Fasew01/SpaceSound-Player/compare/main...HEAD
