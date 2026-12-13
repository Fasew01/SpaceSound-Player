# Прогресс

Фаза: 1 · Шаг: 0

## Сделано

- Создан проект Flutter 3.50.3 для Windows, Android, iOS (`com.fasew01.spacesound`).
- Добавлены зависимости Шага 0, версии зафиксированы точно (без `^`).
- Создана структура `lib/` (feature-first) и `lib/shared/widgets`.
- Настроены тема Material 3 (тёмная), go_router, Riverpod без кодогенерации.
- Логгер: консоль + файл с ротацией, очистка секретов, перехват ошибок.
- Локализация ru/en через ARB + `l10n.yaml`.
- Созданы служебные документы, GPLv3, NOTICE, PRIVACY, DISCLAIMER, SECURITY,
  CONTRIBUTING, CHANGELOG, THIRD_PARTY_LICENSES, ENVIRONMENT.
- Добавлены `docs/DECISIONS.md`, `docs/CONNECTIVITY.md`, `.gitignore`.
- Добавлен минимальный CI (формат, анализатор, тесты).
- Windows: включён режим разработчика, установлен ATL (MSVC v14.51).
- Проверены `flutter build windows --debug` и `flutter run -d windows`:
  окно открывается, показывается название приложения.

## Следующее

- Создать публичный репозиторий `Fasew01/SpaceSound-Player` и выполнить первый push
  (только после подтверждения пользователя).
- Включить защиту ветки `main` в веб-интерфейсе GitHub (делает пользователь).
- Дождаться зелёного CI после первого push и закрыть Шаг 0.

## Не проверено

- Сборка в GitHub Actions — проверяется после первого push.
- Работа на Honor 200 Pro — начнётся с ворот Г1.
- Сборка iOS — ворота Г3 (macOS-раннер).

## Замеры (RAM/старт)

Пока нет. Базовая линия — на Г1-W и в конце Фазы 1.
