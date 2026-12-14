# SpaceSound

SpaceSound — кроссплатформенный open-source музыкальный клиент-агрегатор публичных источников.
Одна кодовая база на Flutter: Windows, Android и iOS (установка через sideload).

> **Статус:** v1.4.1 — рабочая сборка для Windows, Android и iOS (sideload).
> Живой тест на Windows SoundCloud пройден: воспроизведение, пауза, смена
> треков, лайк и волна. Актуальное состояние — в [`docs/PROGRESS.md`](docs/PROGRESS.md).

## Что уже работает

- **Поиск и воспроизведение SoundCloud.** Поиск треков, очередь, автопереход,
  повтор, случайный порядок, таймер сна, громкость и скорость.
- **My Space.** Бесконечная волна с фильтрами настроения, вокала, языка и
  знакомости. Смена фильтра сразу перезапускает волну и играет первый трек.
- **Космический экран My Space.** Чёрная дыра с кольцом Эйнштейна, крупная
  кнопка Play/Pause в центре и кнопки Prev/Next на орбите.
- **Мини-плеер.** Растёт и выезжает плавно, 76 px на десктопе и 68 px на
  телефоне; обложка 52×52, управление и лайк.
- **Караоке-тексты** с lrclib.net: активная строка плавно растёт и
  прокручивается, есть полноэкранный режим.
- **Лайки и история** в локальной базе SQLite (drift), экран «Библиотека».
- **Настройки.** OLED-тема, язык ru/en, лимит кэша обложек, прокси,
  резервная копия профиля, диагностика сети и потока.
- **Windows.** media_kit (libmpv), мост HLS → локальный MP4, трей,
  медиа-клавиши, портативный ZIP.
- **Android и iOS.** just_audio + audio_service: фоновое воспроизведение и
  управление из шторки.
- **Анимации.** Единые пружинные переходы, мгновенный отклик чипов,
  плавная смена вкладок.

## Что планируется

- Второй источник (YouTube-зеркала) в интерфейсе.
- Плейлисты и импорт своих подборок.
- Воспроизведение локальных аудиофайлов пользователя (Фаза 2).
- Офлайн-кэш обложек и текстов с ручной очисткой.

Сетевые треки воспроизводятся **только онлайн**. Аудиоданные не сохраняются на диск
ни целиком, ни частично — см. раздел 5 технического задания и [`PRIVACY.md`](PRIVACY.md).

## Платформы

| Платформа | Формат поставки |
|---|---|
| Windows 10/11 x64 | портативный ZIP |
| Android 8+ | APK |
| iOS 13+ | неподписанный `.ipa` (sideload) |

Официального релиза в App Store не будет: лицензия GPLv3 несовместима с правилами магазина.

## Технологии

- Flutter 3.50.3 / Dart 3.14.3
- Riverpod (состояние), go_router (навигация), dio (сеть)
- drift / SQLite (локальная база), media_kit (libmpv на Windows)
- just_audio + audio_service (аудио и фон на Android и iOS)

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

---

## English summary

SpaceSound is an open-source, cross-platform music client aggregator built with Flutter.
It searches and streams music from public sources. Network tracks require an internet
connection and are never saved to disk. Licensed under GNU GPLv3. Not affiliated with
YouTube, SoundCloud or Yandex. See [`DISCLAIMER.md`](DISCLAIMER.md).
