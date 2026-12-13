# Прогресс

Фаза: 1 · Шаг: 0 — закрыт 13.12.2026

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
- Создан публичный репозиторий `Fasew01/SpaceSound-Player`, выполнен первый push.
- CI зелёный: run `49098490328`, job `analyze-and-test` — 1 м 27 с
  (формат, анализатор, тесты).
- Защита ветки `main` включена: обязательный PR, обязательная проверка
  `analyze-and-test`, запрет force-push и удаления; владелец в bypass-списке.
- Повторный CI на docs-коммите зелёный: run `49099179022`, 52 с.

## Следующее

- Ворота Г1: спайк аудио на Android в ветке `spike/audio` (Раздел 3.8).
- Перед Г1: проверить подключение Honor 200 Pro (`flutter devices`,
  `adb devices`) и пройти чек-лист ворот.

## Не проверено

- Работа на Honor 200 Pro — начнётся с ворот Г1.
- Сборка iOS — ворота Г3 (macOS-раннер).
- Предупреждение CI «Node.js 20 deprecated» для `actions/checkout@v4` —
  не влияет на результат, обновление действия отдельной задачей.

## Замеры (RAM/старт)

Пока нет. Базовая линия — на Г1-W и в конце Фазы 1.
