# Доступность источников

Замеры делаются на Г2 (Раздел 17): домашний интернет и мобильная сеть,
без VPN и с прокси. Истину решает клиентская гонка на устройстве —
проверка зеркал в GitHub Actions (США) не равна доступности в РФ.

**Важно:** все замеры ниже сделаны на ПК владельца при включённом локальном
обходе блокировок (DPI). Сеть не «чистая»: часть запросов идёт через
локальный обход. Отдельно без обхода не мерили.

| Дата | Сеть (дом/моб) | Источник/маршрут | Итог (OK/ошибка) | Задержка | Комментарий |
|---|---|---|---|---|---|
| 2026-12-13 | дом, ПК, обход DPI вкл. | `youtube.com`, `youtubei.googleapis.com` | OK (200 / 405) | 0,5–0,9 с | страница и API открываются |
| 2026-12-13 | дом, ПК, обход DPI вкл. | YouTube-потоки через `youtube_explode_dart 3.1.0`, клиенты `ios`, `androidSdkless`, `android`, `androidVr`, `tv` | ошибка: 403 (stream 137), «Sign in to confirm you're not a bot» | 0,1–8,2 с | поиск работает (20 результатов); ни один клиент без JS-челленджа не отдал аудио |
| 2026-12-13 | дом, ПК, обход DPI вкл. | Зеркала: `api.piped.private.coffee`, `pipedapi.kavin.rocks`, `pipedapi.adminforge.de`, `pipedapi.reallyaweso.me`, `yewtu.be`, `inv.nadeko.net`, `invidious.nerdvpn.de`, `iv.melmac.space` | ошибки 500, 403, 410, не-JSON, 401, таймауты | 0,3–6 с | ни одно зеркало не отдало поток |
| 2026-12-13 | дом, ПК, обход DPI вкл. | SoundCloud: `soundcloud.com`, `api-v2.soundcloud.com` | OK (200, 401 без ключа) | 0,2–0,5 с | `client_id` извлекается из JS-бандла автоматически |
| 2026-12-13 | дом, ПК, обход DPI вкл. | SoundCloud поиск (`/search/tracks`) | OK, 25 треков | 0,5–1 с | полные треки: `policy=ALLOW`; превью: `policy=SNIP`, 30 с |
| 2026-12-13 | дом, ПК, обход DPI вкл. | SoundCloud аудио: HLS `playback.media-streaming.soundcloud.cloud` | OK: плейлист 49 строк, 21 сегмент, `Range` → 206 | сегмент 0,2–1,0 с | полный трек 205 с, перемотка работает |
| 2026-12-13 | дом, ПК, обход DPI вкл. | lrclib.net `/api/get` | OK | 0,5 с | `syncedLyrics` и `plainLyrics` есть |
| 2026-12-13 | дом, ПК | SOCKS5: `socks5_proxy 2.1.2` + локальный тестовый сервер | OK | 0,3–0,6 с | `HttpClient` (и `dio`) через SOCKS5 отдают 200 |
| — | мобильная сеть | все источники | не проверено | — | нужен замер с телефона владельца |

## Поиск релазов (iTunes Search и Deezer)

Релизы артистов и альбомов ищутся в двух публичных каталога: iTunes Search API
(`https://itunes.apple.com/search`) и Deezer API (`https://api.deezer.com/search/album`).
Запросы идут параллельно, результаты дедупятся по нормализованному названию
(`- Single`, `- EP`, `- Album`, лишние скобки и регистр), таймаут — 10 с на набор пары.

Официальный трек-лист открытого альбома/EP загружается по ID конкретного релиза:
iTunes `https://itunes.apple.com/lookup?id=<collectionId>&entity=song&limit=200`
(обложка — `artworkUrl100` с заменой на `600x600bb`) или Deezer
`https://api.deezer.com/album/<id>` (обложка — `cover_xl`). Треки сортируются по
номеру в релизе. Если ID не передан, релиз ищется через `searchArtistReleases`
с сопоставлением по нормализованному названию.

## Резервные прокси-зеркала SoundCloud (v1.6.4)

Запросы к `api-v2.soundcloud.com` и `soundcloud.com` идут с таймаутами на запрос:
7 с на соединение, 10 с на ответ и передачу. При таймауте или ошибке соединения
`SoundCloudClient` автоматически повторяет запрос через прокси-префиксы из секции
`soundcloud` файла `assets/mirrors.json` (префикс получает исходный URL в
url-encoded виде); при недоступности одного прокси пробуется следующий.

| Префикс прокси | Назначение | Статус замера |
|---|---|---|
| `https://corsproxy.io/?url=` | CORS-прокси, первым в списке | проверяется на живом запросе; замер с устройства не фиксировался |
| `https://api.allorigins.win/raw?url=` | резервный CORS-прокси | проверяется на живом запросе; замер с устройства не фиксировался |
| `https://api.codetabs.com/v1/proxy?quest=` | второй резервный прокси | проверяется на живом запросе; замер с устройства не фиксировался |

Секция `soundcloud` поддерживается вручную и сохраняется скриптом
`scripts/update_mirrors.py` при ежедневном автообновлении Piped/Invidious-зеркал.
Персональные токены и ключи в репозиторий не попадают: `client_id` SoundCloud
добывается анонимно на устройстве пользователя и кэшируется локально.

Матчинг SoundCloud при недоступном YouTube-потоке делает не более двух поисковых
запросов последовательно (основной `artist - title`, запасной — только если первый
ничего не дал), без параллельного залпа.

## Импорт плейлистов и фото артистов (v1.6.5)

Импорт публичных плейлистов по ссылке (`PlaylistImportService`) обращается только к
публичным страницам без авторизации:

| Площадка | URL / запрос | Что извлекается |
|---|---|---|
| SoundCloud | `soundcloud.com/.../sets/...`, короткие `on.soundcloud.com/...` | редирект, hydration (`window.__sc_hydration`) или API-ответ |
| YouTube Music / YouTube | `music.youtube.com/playlist?list=...`, `youtube.com/playlist?list=...` | `ytInitialData` (`musicPlaylistShelfRenderer`/`playlistVideoRenderer`) |
| Яндекс Музыка | `music.yandex.ru/.../playlists/...` | `__INITIAL_STATE__` / `og:title` |
| Spotify | `open.spotify.com/playlist/...` (embed-страница) | `__NEXT_DATA__`, `og:title` |

Строки `Исполнитель - Название` после разбора ищутся через уже подключённые
источники (`MusicSource.searchTracks`), поэтому импорт не создаёт дополнительных
сетевых маршрутов, кроме самих публичных страниц. Прогресс отображается в UI
(`onProgress`), все запросы к страницам идут через общий `Dio` с
`NetworkLimits.browserUserAgent`.

Аватарки артистов (`artistAvatarProvider`) запрашиваются в порядке:

1. Deezer Artist API — `https://api.deezer.com/search/artist` (`picture_xl`/`picture_big`);
2. SoundCloud — `/search/users` (`soundcloud_client.searchUserAvatar`);
3. YouTube Music / YouTube — аватар канала в результатах поиска;
4. фолбэк — обложка популярного трека артиста.

При недоступности любого из шагов используется следующий, поэтому отсутствие
Deezer или SoundCloud не ломает отображение профиля. Зеркала SoundCloud остаются
прежними (секция `soundcloud` в `assets/mirrors.json`).

## RusMp3 и адаптивный выбор источников (v1.6.7)

Резервный источник без VPN — `RusMp3Source`: зеркало `https://muzofond.fm`
(поиск `/search/<query>`) и открытые страницы `https://hitmotop.com` (поиск
`search?q=...`). Список зеркал хранится в секции `ru_mp3_mirrors` файла
`assets/mirrors.json` и сохраняется скриптом `scripts/update_mirrors.py`.
Запросы идут через общий `Dio` с `NetworkLimits.browserUserAgent`; общий бюджет
на все зеркала и парсинг — 3 с, делимый между зеркалами, `Content-Type`
проверяется на аудио, HTML разбирается в `Isolate.run`; любая ошибка или смена
вёрстки даёт пустой список.

MP3-потоки `muzofond`/`hitmotop` требуют браузерный `User-Agent` и `Referer`
(`https://muzofond.fm/` или `https://hitmotop.com/`); `StreamRequestHeaders`
передаёт их в пробах, в `just_audio` (`AudioSource.uri(headers: ...)`) и в
`media_kit` (`Media(httpHeaders: ...)`). На Android манифест разрешает cleartext и
редиректы `https -> http` через `res/xml/network_security_config.xml`. Замер
22.12.2026 с ПК без VPN: `muzofond.fm/search/Кино Группа крови` — 5 треков,
`dl3s5.muzofond.fm/...` — HTTP 206, `audio/mpeg`, 32 КБ, сигнатура `ID3`;
`hitmotop.com` с этого адреса — HTTP 403 и пропускается без ошибки. Повторить
проверку: `dart tools/probe_rus_mp3.dart`.

Порядок и гонка источников управляются `AdaptiveSourceScorer`: при запуске
параллельно проверяются YouTube Music (InnerTube), SoundCloud, RusMp3 и Audius
(таймауты 4–6 с), замеряется пинг, перепроверка — каждые 10 минут. YouTube Music
всегда первый; резервные источники подключаются с форой 350 мс
(`NetworkLimits.priorityHeadStart`) или сразу после ошибки приоритетного.
Статус, пинг и ошибка каждого источника показываются в «Диагностике».

| Источник | URL / запрос | Статус замера |
|---|---|---|
| RusMp3 | `muzofond.fm/search/...`, `hitmotop.com/search?q=...` | 22.12.2026 ПК без VPN: `muzofond` отдал MP3 206 `audio/mpeg`; `hitmotop` — 403, пропущен |
| YouTube Music | InnerTube `youtubei/v1/player` | прогревается скорером; при `LOGIN_REQUIRED` источник помечается недоступным |
| SoundCloud | `api-v2.soundcloud.com` + `client_id` | прогревается скорером |
| Audius | публичные узлы Audius API | прогревается скорером; матчинг по метаданным |

При обрыве потока плеер сохраняет позицию и делает до 2 попыток с нового
источника; обрыв в первые 3 с после старта или восстановления сразу переводит
трек в недоступные и включает следующий.

## Живой поиск артистов (v1.7.0)

Экран «Выберите любимых исполнителей» ищет артистов каскадом: YouTube Music
(InnerTube `search`) → Deezer `https://api.deezer.com/search/artist` → iTunes
`https://itunes.apple.com/search?entity=musicArtist`. Замер 22.12.2026 с ПК
владельца (домашняя сеть):

| Дата | Сеть | Источник | Итог | Комментарий |
|---|---|---|---|---|
| 2026-12-22 | дом, ПК | `api.deezer.com/search/artist?q=Kanye%20West` | HTTP 200, JSON | возвращает `picture_xl`/`picture_big` |
| 2026-12-22 | дом, ПК | `itunes.apple.com/search?entity=musicArtist` | HTTP 200, JSON | имена артистов без обложки; фото берётся из `entity=song` |
| 2026-12-22 | дом, ПК | `music.youtube.com/youtubei/v1/search` | HTTP 200, JSON | channel-элементы `MUSIC_PAGE_TYPE_ARTIST` с фото канала |
| 2026-12-22 | дом, ПК | `cdn-images.dzcdn.net/.../bb76c2ee.../1000x1000-000000-80-0-0.jpg` (Kanye West) | HTTP 200, image/jpeg | URL закреплён как проверенный для Kanye West |

Deezer и iTunes не требуют VPN и служат резервом, если YouTube Music
недоступен. Мобильная сеть для этих запросов не проверялась.
