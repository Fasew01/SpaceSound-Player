# Окружение разработки

Проверено пользователем 13.12.2026.

| Параметр | Значение |
|---|---|
| ОС | Windows 11 x64 |
| Flutter | 3.50.3, channel stable, `C:\src\flutter` |
| Framework revision | 493b58a7f9 (2026-12-10) |
| Dart | 3.14.3 |
| DevTools | 2.61.0 |
| Android SDK | `C:\Android`, build-tools 35.0.0/36.0.0, платформы android-35/36/37, NDK 28.2, CMake 3.22.1, лицензии приняты |
| JDK | Microsoft OpenJDK 17, `C:\Android\jdk` |
| Windows-сборка | Visual Studio Build Tools 2026 (18.11.3), C++ desktop workload |
| Git / gh | установлены, `gh` авторизован как `Fasew01` (https) |
| Тестовое устройство | Honor 200 Pro, Android 17 (API 37), MagicOS; отладка по Wi-Fi (USB-отладка не поднялась) |
| macOS | нет; iOS собирается только в GitHub Actions на macOS-раннере |

## Параметры проекта

| Параметр | Значение |
|---|---|
| Название | SpaceSound |
| Репозиторий | `Fasew01/SpaceSound-Player` (публичный) |
| Локальная папка | `C:\Projects\SpaceSound` |
| Dart-имя пакета | `spacesound` |
| Application ID / Bundle ID | `com.fasew01.spacesound` |
| Лицензия | GNU GPLv3 |
| Язык UI по умолчанию | русский (+ английский) |

## Важное для Windows

Для сборки с плагинами Flutter на Windows требуется **режим разработчика**
(Developer Mode): он разрешает создание симлинков для плагинов.
Путь: `Параметры → Система → Для разработчиков → Режим разработчика`.
**Статус: включён 13.12.2026.**

Для `flutter_secure_storage_windows` нужен компонент **ATL** в Visual Studio
Build Tools. **Статус: установлен 13.12.2026** —
«ATL-библиотека C++ для x64/x86 (MSVC v14.51)».

## CI

Версия Flutter закреплена в `.github/workflows/ci.yml` (`flutter-version: '3.50.3'`).
При обновлении SDK менять это значение и таблицу выше синхронно.
