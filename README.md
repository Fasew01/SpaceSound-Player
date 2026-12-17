![SpaceSound](assets/brand/github_banner.png)

# SpaceSound

SpaceSound — кроссплатформенный open-source музыкальный клиент-агрегатор публичных источников. Поиск по имени: SpaceSound, Space Sound, SpaceSound Player, СпейсСаунд, Спейс Саунд.

SpaceSound is an open-source, cross-platform music client aggregator built with Flutter. It searches and streams music from public sources such as YouTube Music and SoundCloud, with automatic fallback and mirror support. Network tracks require an internet connection and are never saved to disk.

One code base on Flutter: Windows, Android and iOS (install via sideload).

> **Статус:** v1.6.3 — рабочая сборка для Windows, Android и iOS (sideload).
> Живой тест на Windows SoundCloud пройден: воспроизведение, пауза, смена
> треков, лайк и волна. Актуальное состояние — в [`docs/PROGRESS.md`](docs/PROGRESS.md).

## Скачать

[![GitHub Releases](https://img.shields.io/github/v/release/Fasew01/SpaceSound-Player)](https://github.com/Fasew01/SpaceSound-Player/releases/latest)

[Последняя версия — GitHub Releases](https://github.com/Fasew01/SpaceSound-Player/releases/latest)

## Что уже работает

- **Единый поиск и стриминг YouTube Music + SoundCloud** с авто-фолбэком и зеркалами: поиск и стриминг по YouTube Music и SoundCloud; поток резолвится с коротким таймаутом и автопереходом к следующему источнику.
- **Умная «Моя волна»** с тонкими фильтрами (настроение, характер, язык, знакомость): подбор через YouTube Music (InnerTube) и SoundCloud, при «холодном старте» без лайков берёт чарты YouTube Music (регион RU, затем глобальные ZZ и домашняя подборка).
- **Лайки и дизлайки** артистов и треков.
- **Разделение совместных исполнителей, альбомы и синглы**: открытие страницы артиста и экранов альбома/EP с треками; треки внутри альбома определяются по совпадению альбома (с фолбэком на все треки артиста).
- **Точные тексты песен**: каскад LRC-тайминги (lrclib.net) → обычный текст → Genius.
- **Локальный профиль и синхронизация** через WebDAV/JSON: база SQLite (drift) с лайками, историей и очередью; экспорт/импорт JSON и синхронизация через WebDAV.
- **220+ автотестов.**

Дополнительные возможности:

- **Космический экран My Space.** Чёрная дыра с кольцом Эйнштейна, крупная кнопка Play/Pause в центре и кнопки Prev/Next на орбите.
- **Живая очередь.** Позади хранится вся история сессии, впереди — 5 треков. Если впереди меньше 5 или очередь очищена, волна сама добирает новые треки.
- **«Мне нравится».** Обложки сохраняются в SQLite и дозагружаются для старых записей; нажатие на трек запускает весь список лайков с этого места.
- **Мини-плеер.** Растёт и выезжает плавно, 76 px на десктопе и 68 px на телефоне; обложка 52×52, управление и лайк.
- **Караоке-тексты.** Умный каскад источников: сначала синхронизированные LRC-тайминги (lrclib.net), затем обычный текст, а резервным источником служит Genius.
- **Лайки, история и библиотека** в локальной базе SQLite (drift). Медиатека показывает треки плиткой; пользовательские плейлисты создаются сразу, без ожидания перезагрузки, и удаляются с подтверждением.
- **Настройки.** OLED-тема, язык ru/en, лимит кэша обложек, прокси, резервная копия профиля, диагностика сети и потока. Диагностика проверяет YouTube Music (InnerTube), Genius и показывает приоритет источников подбора в карточке и в копируемом отчёте.
- **Windows.** media_kit (libmpv), мост HLS → локальный MP4, трей, медиаклавиши, установщик Inno Setup и портативный ZIP.
- **Android и iOS.** just_audio + audio_service: фоновое воспроизведение и управление из шторки. Потоки резолвятся с коротким таймаутом (2,5 с на источник) и автопереходом к следующему источнику.
- **ПК-интерфейс.** Сайдбар 220 px с крупными иконками и подписями, крупнее шрифты, отступы и обложки в списках.
- **Анимации.** Единые пружинные переходы, мгновенный отклик чипов, плавная смена вкладок.

## Что планируется

- Импорт своих подборок по ссылке.
- Воспроизведение локальных аудиофайлов пользователя (Фаза 2).
- Офлайн-кэш обложек и текстов с ручной очисткой.

Сетевые треки воспроизводятся **только онлайн**. Аудиоданные не сохраняются на диск
ни целиком, ни частично — см. раздел 5 технического задания и [`PRIVACY.md`](PRIVACY.md).

## Платформы

| Платформа | Формат поставки |
|---|---|
| Windows 10/11 x64 | установщик `SpaceSound-Setup.exe` и портативный ZIP |
| Android 8+ | APK |
| iOS 13+ | неподписанный `.ipa` (sideload) |

Официального релиза в App Store не будет: лицензия GPLv3 несовместима с правилами магазина.

## Технологии

- Flutter 3.50.3 / Dart 3.14.3
- Riverpod (состояние), go_router (навигация), dio (сеть)
- drift / SQLite (локальная база), media_kit (libmpv на Windows)
- just_audio + audio_service (ауто и фон на Android и iOS)

## Сборка и запуск

Требования: Flutter 3.50.3, Android SDK, Visual Studio Build Tools с компонентом
«Разработка классических приложений на C++». Подробности — в [`ENVIRONMENT.md`](ENVIRONMENT.md).

```powershell
flutter pub get
flutter run -d windows
```

Проверки перед коммитом:

```powershell
dart format .
flutter analyze
flutter test
```

## Скриншоты

Скриншоты интерфейса будут добавлены в `docs/screenshots/`.

| Скриншот | Что показывает |
|---|---|
| `docs/screenshots/desktop.png` | Десктоп: сайдбар, космический экран My Space и плеер |
| `docs/screenshots/mobile.png` | Телефон: нижняя панель и мини-плеер |
| `docs/screenshots/player.png` | Полный плеер с обложкой и караоке-текстом |

## Документация

- [`docs/PROGRESS.md`](docs/PROGRESS.md) — текущее состояние проекта.
- [`docs/DECISIONS.md`](docs/DECISIONS.md) — принятые решения и причины.
- [`docs/CONNECTIVITY.md`](docs/CONNECTIVITY.md) — замеры доступности источников.
- [`ENVIRONMENT.md`](ENVIRONMENT.md) — окружение разработки.
- [`PRIVACY.md`](PRIVACY.md) — какие данные и куда уходят.
- [`SECURITY.md`](SECURITY.md) — как сообщить об уязвимости.
- [`CONTRIBUTING.md`](CONTRIBUTING.md) — правила участия.

## Лицензия

Проект распространяется по лицензии **GNU GPLv3** — полный текст в [`LICENSE`](LICENSE).
Copyright (C) 2026 Fasew01. Сторонние компоненты — [`THIRD_PARTY_LICENSES.md`](THIRD_PARTY_LICENSES.md).

## Дисклеймер

Проект не аффилирован с YouTube, SoundCloud, Яндексом и другими сервисами.
Товарные знаки принадлежат их владельцам. Подробности — [`DISCLAIMER.md`](DISCLAIMER.md).
