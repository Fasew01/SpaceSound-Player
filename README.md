# SpaceSound

SpaceSound — кроссплатформенный open-source музыкальный клиент-агрегатор публичных источников.
Одна кодовая база на Flutter: Windows, Android и iOS (установка через sideload).

> **Статус:** ранняя разработка (Шаг 0). Приложение пока не воспроизводит музыку.
> Актуальное состояние — в [`docs/PROGRESS.md`](docs/PROGRESS.md).

## Что планируется

- Поиск и потоковое воспроизведение треков из публичных источников.
- Очередь, лайки, история прослушивания, плейлисты.
- Бесконечное радио «My Space».
- Синхронизированные тексты песен (lrclib.net).
- Воспроизведение локальных аудиофайлов пользователя (Фаза 2).
- Windows: медиа-клавиши, системный медиа-оверлей, портативный ZIP.
- Android: фоновое воспроизведение, шторка, управление с гарнитуры.
- iOS: неподписанный `.ipa` для AltStore / SideStore / Sideloadly.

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
- drift / SQLite (локальная база, план)
- just_audio + audio_service (аудио и фон, план)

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
