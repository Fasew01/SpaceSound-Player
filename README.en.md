![SpaceSound](assets/brand/github_banner.png)

# SpaceSound

🌐 [Русский](README.md) | **English**

**SpaceSound** is an open-source music client for Windows, Android and iOS. It searches public sources, builds a personal flow and streams music online.

[![Release v1.7.2](https://img.shields.io/badge/release-v1.7.2-blue)](https://github.com/Fasew01/SpaceSound-Player/releases/tag/v1.7.2)
[![License GPLv3](https://img.shields.io/badge/license-GPLv3-green)](LICENSE)
[![Platforms](https://img.shields.io/badge/platforms-Windows%20%7C%20Android%20%7C%20iOS-lightgrey)](#install-on-windows-android-and-ios-sideload)

[Download v1.7.2](https://github.com/Fasew01/SpaceSound-Player/releases/tag/v1.7.2)

## Key features

- **Sleep preset.** A separate mode picks noise, rain, thunder, ocean, fireplace and calm ambient sounds. Regular songs with a beat do not enter this mode.
- **Smart lyrics.** The app picks the `LRCLIB` record with the real album instead of a spam duplicate of the track name. When several texts fit, the lyrics and karaoke window shows a `↻` button to switch versions; the choice is saved for the track.
- **"My Flow".** A personal wave with mood, character, language and familiarity filters. Selections come from a graph of related artists and update as you listen.
- **One search across public catalogues.** Tracks, artists and albums in one list, with filters and an artist page.
- **Live queue.** The current session history is kept, and the next tracks are added and prefetched automatically.
- **Fullscreen player.** Cover art, queue control, sleep timer and large controls on a phone. On a desktop the player is made for 2K and 4K screens.
- **Library and profile.** Likes, dislikes, history, user playlists and a local database.
- **Playlist import by link.** Public collections from SoundCloud, YouTube / YouTube Music, Yandex Music and Spotify.
- **Backup and WebDAV.** Profile export to JSON and sync between devices.

## Network modes

- **Main mode — with stable access to global sources.** The app uses artist-graph recommendations and studio original tracks.
- **Reserve mode — when part of the external sources is limited in the user's network.** The player switches automatically to open music catalogues and mirrors. Selections follow your favourite artists and "My Flow" filters. They may be less accurate or offer available versions of tracks, but the app keeps working directly without extra network setup.

## Screenshots

### "My Flow" on a desktop

!["My Flow" on a desktop](docs/screenshots/desktop-my-space.png)

### "My Flow" on a phone

!["My Flow" on a phone](docs/screenshots/mobile-my-space.png)

### Player and lyrics

![Player with karaoke lyrics](docs/screenshots/player-lyrics.png)

### Search

![Smart search](docs/screenshots/search.png)

### Favourite artist picker

![Favourite artist picker](docs/screenshots/onboarding-artists.png)

### Settings

![Settings](docs/screenshots/settings.png)

<details>
<summary>Architecture details and the full feature list</summary>

### Sources and playback

- **Multi-source cascade.** Search and playback check the available sources in turn: YouTube Music, backup mirrors, SoundCloud, open catalogues and other public services. A dead source is skipped and the track plays from the next one.
- **Fast first track.** While the app does not know the current network yet, YouTube, SoundCloud and RusMp3 start together; a blocked YouTube does not delay the first sound.
- **Adaptive source choice.** The app checks source availability and latency in advance and refreshes their status in the background. The current state is shown in "Diagnostics".
- **Fast start and recovery.** A stream is resolved with a short timeout. The next track is prefetched, and an interruption resumes from the saved position.
- **HLS and progressive streams.** A progressive `sndcdn.com` stream is preferred when available. HLS goes through a local bridge that passes segments as they arrive.
- **Full tracks first.** An exact `RusMp3` hit (level 1: title, artist and duration) starts before the unstable SoundCloud HLS bridge (`playback.media-streaming.soundcloud.cloud`). Without an exact hit the HLS bridge or YouTube plays. 30-second Go+ previews and remixes are the last choice.
- **Cooldowns of stalled hosts.** A host that stalls on an HLS segment gets a local cooldown, and the player takes the next source at once.
- **A broken stream is not a track end.** A broken stream does not count as a full listen: the app restores the same track once from the saved position through another source.
- **No false "no connection".** A skip caused by a host cooldown, or one after a recent successful request, shows no "no connection" screen and does not pause the player. The screen appears only after 6 real network errors in a row.
- **Reliable auto-advance.** On Android the background switch to the next track keeps the notification and controls in a correct state.
- **Strict matching.** The app does not accept neural covers, parodies, concert or fan reuploads instead of the studio original. When the track title equals the artist name, another song with a similar title is not accepted.

### "My Flow" and recommendations

- The selection uses likes, history, favourite artists and the chosen filters.
- Related artists come from a two-step graph: direct neighbours first, then their neighbours. A wave never closes on a few names.
- A cold start uses popular collections for the app language and onboarding favourite artists.
- The "Sleep" preset is a separate filter set for noise, rain, thunder, ocean, fireplace and calm ambient.
- With active filters the taste profile is isolated: listens do not enter the recommendation history and do not change artist and tag weights.
- A source is pinned to a wave, and queries adapt to the chosen filters.
- Restarting a wave during a background load waits for it to finish. Repeated taps are ignored while a load runs.

### Search, artists and releases

- Smart search lifts official releases and artist matches, and merges duplicates.
- Live artist search in onboarding and settings.
- Artist, album and single pages with artwork and track lists.
- Joint artists are split, and release order stays stable.

### Lyrics

- Source cascade: synced LRC timing, plain text and a reserve source.
- The `LRCLIB` ranker chooses a record by album and duration: a duplicate title, an empty album name, a timing string or a domain never replace a real record.
- The `↻` button switches lyrics versions; the chosen version is saved for the track.
- The variant list loads in the background, so the `↻` button also appears for liked and already played tracks.
- The active line is centred automatically, and one timing offset applies to all tracks.
- On a track change the old text is cleared at once and the new text loads from the top.
- Fullscreen mode with a stretched backdrop and large buttons.

### Library, import and sync

- Local SQLite database: likes, dislikes, history, queue and user playlists.
- Public playlist import by link: SoundCloud, YouTube / YouTube Music (`lockupViewModel` rows), Yandex Music (`richTracks`), VKontakte (public links and text) and Spotify (through a proxy or SOCKS5).
- The collection name and track list are detected automatically.
- Profile backup to JSON through the system file picker.
- Profile sync through WebDAV.

### Interface

- Space "My Flow" screen with an orb and control buttons.
- Mini player and fullscreen player with large buttons on Android.
- Like and dislike in the player, mini player and Android notification.
- Adaptive layout for desktop, tablet and phone; a large desktop player on 2K and 4K.
- Interface scale: automatic, 100%, 115% and 130%.
- Dark OLED theme, Russian and English languages.
- Settings for favourite artists, artwork cache, proxy, backup and diagnostics.

### Security and build verification

- Local architecture with no project servers: streaming service passwords and tokens are never given to the app and are never stored.
- The proxy password is kept in the OS secure storage.
- Secrets never enter JSON profile backups.
- Every release ships `SHA256SUMS.txt` with the hashes of the build files.
- The Android certificate SHA-256 fingerprint is permanent: `f87f9ccc1ba0d7750f7cce99ecdbcc9796438cadf7e5ba84ce13a5ee3b43ad96`.
- The source is open under GPLv3: anyone can check the code and repeat the build.

### Reliability

- 480+ automated tests: network, sources, recommendations, import, player, widget tests.
- Heavy parsing runs in isolates; network requests have retries and timeouts.
- Network and stream diagnostics with a copyable report and log.

Network tracks play online only. Audio data is never stored on disk in full or in part. See [`PRIVACY.md`](PRIVACY.md) for details.

</details>

<details>
<summary>Install on Windows, Android and iOS (sideload)</summary>

| Platform | Package |
|---|---|
| Windows 10/11 x64 | `SpaceSound-Setup.exe` installer and a portable ZIP |
| Android 8+ | APK |
| iOS 13+ | unsigned `.ipa` (sideload) |

### Windows

Run `SpaceSound-Setup.exe` or unpack the portable ZIP. If Windows shows a SmartScreen warning about an unknown publisher, click **"More info → Run anyway"**.

### Android

Download the APK from release v1.7.2 and install it. Allow installs from the chosen source if the system asks.

### iOS (sideload)

There is no App Store release: the GPLv3 licence is incompatible with store rules. An unsigned `.ipa` is attached to the GitHub release. You can install it in one of these ways:

- **AltStore** — needs a PC with AltServer. Connect the iPhone by cable, install AltStore on the phone and open `SpaceSound-*.ipa` in AltStore. The signature must be refreshed every 7 days; AltServer does this automatically on the same Wi-Fi network.
- **Sideloadly** — Windows or macOS, an Apple ID is needed. Connect the iPhone, drop the `.ipa` into Sideloadly, enter the Apple ID and install. A free Apple ID signature lasts 7 days; reinstall to refresh it.
- **TrollStore** — no re-signing and no PC, only on vulnerable iOS versions. Open the `.ipa` in TrollStore and install; the signature does not expire.

</details>

<details>
<summary>Build from source and technical documentation</summary>

### Stack

- Flutter 3.50.3 / Dart 3.14.3
- Riverpod, go_router, dio
- drift / SQLite
- media_kit (libmpv) on Windows
- just_audio + audio_service on Android and iOS

### Requirements

Flutter 3.50.3, Android SDK, Visual Studio Build Tools with the "Desktop development with C++" workload. See [`ENVIRONMENT.md`](ENVIRONMENT.md) for details.

### Run

```powershell
flutter pub get
flutter run -d windows
```

### Checks before a commit

```powershell
dart format lib test
flutter analyze
flutter test
```

### Release build

```powershell
flutter build windows --release
flutter build apk --release --split-per-abi
```

### Documentation

- [`docs/PROGRESS.md`](docs/PROGRESS.md) — current project state.
- [`docs/DECISIONS.md`](docs/DECISIONS.md) — decisions and reasons.
- [`docs/CONNECTIVITY.md`](docs/CONNECTIVITY.md) — source availability measurements.
- [`ENVIRONMENT.md`](ENVIRONMENT.md) — development environment.
- [`PRIVACY.md`](PRIVACY.md) — what data goes where.
- [`SECURITY.md`](SECURITY.md) — how to report a vulnerability.
- [`CONTRIBUTING.md`](CONTRIBUTING.md) — contribution rules.

</details>

## Feedback

Found a bug or have an idea? Open a [GitHub Issue](https://github.com/Fasew01/SpaceSound-Player/issues) or a [GitHub Discussion](https://github.com/Fasew01/SpaceSound-Player/discussions). Include the platform, app version and steps to reproduce.

## License

SpaceSound is distributed under the **GNU GPLv3** licence. Full text in [`LICENSE`](LICENSE). Copyright (C) 2026 Fasew01. Third-party components are listed in [`THIRD_PARTY_LICENSES.md`](THIRD_PARTY_LICENSES.md).

## Legal disclaimer

SpaceSound is solely an open client interface — an aggregator of public streams. The app does not store, cache or distribute audio files, artwork or lyrics. All artist names, track titles, album covers and lyric excerpts shown in the demonstration screenshots were loaded in real time from open sources, are provided solely to demonstrate the interface, remain the property of their lawful rights holders and will be promptly removed or replaced upon their request. The project is not affiliated with music services or rights holders; trademarks belong to their owners. See [`DISCLAIMER.md`](DISCLAIMER.md) for details.
