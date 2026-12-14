# Changelog

Все заметные изменения проекта. Формат — [Keep a Changelog](https://keepachangelog.com/ru/1.1.0/),
версии — [SemVer](https://semver.org/lang/ru/).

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
