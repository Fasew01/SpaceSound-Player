# Сторонние лицензии

Проект распространяется по GNU GPLv3. Ниже — прямые зависимости и их лицензии.
Полные тексты лицензий находятся в каталогах соответствующих пакетов
(`%LOCALAPPDATA%\Pub\Cache` на Windows) и в каталоге `LICENSES` итоговой сборки.

## Основные зависимости

| Компонент | Лицензия |
|---|---|
| Flutter SDK, Dart SDK | BSD-3-Clause |
| material_ui | BSD-3-Clause |
| cupertino_icons | MIT |
| flutter_riverpod / riverpod | MIT |
| go_router | BSD-3-Clause |
| dio | MIT |
| logger | MIT |
| shared_preferences | BSD-3-Clause |
| path_provider | BSD-3-Clause |
| flutter_secure_storage | BSD-3-Clause |
| connectivity_plus | BSD-3-Clause |
| package_info_plus | BSD-3-Clause |
| url_launcher | BSD-3-Clause |
| intl | BSD-3-Clause |
| just_audio | MIT |
| audio_service | MIT |
| audio_session | MIT |
| permission_handler | MIT |

## Инструменты разработки

| Компонент | Лицензия |
|---|---|
| flutter_lints | BSD-3-Clause |
| mocktail | MIT |
| build_runner | BSD-3-Clause |

## Нативные бинарники

Пакеты, поставляющие libmpv и FFmpeg, будут добавлены на этапе аудио (Г1).
Перед первым релизом нужно отдельно проверить, какая сборка поставляется
(GPL или LGPL), и зафиксировать вывод в `docs/DECISIONS.md` — от этого зависят
условия распространения бинарников.

Экран «Лицензии» внутри приложения появится в Фазе 3; он будет собираться
из `LICENSES` Flutter-сборки и этого файла.
