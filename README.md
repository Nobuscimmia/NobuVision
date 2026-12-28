<div align="center">

<img src="docs/logo.png" width="120" alt="NobuVision logo">

# NobuVision

**Your cinema, everywhere.**
A personal media center for films, TV shows, anime, music, manga and books,
built with Flutter for Windows and Android.

**English** · [Italiano](README.it.md)

[**⬇ Download for Windows & Android**](../../releases/latest) · [How to install](#download--install)

![Version](https://img.shields.io/badge/version-0.4.23-E8B84A)
![Flutter](https://img.shields.io/badge/Flutter-3.44-02569B?logo=flutter&logoColor=white)
![Dart](https://img.shields.io/badge/Dart-3.12-0175C2?logo=dart&logoColor=white)
![Platforms](https://img.shields.io/badge/platforms-Windows%20%7C%20Android%20%7C%20Android%20TV-444)
![Languages](https://img.shields.io/badge/UI-IT%20%C2%B7%20EN%20%C2%B7%20DE%20%C2%B7%20ES%20%C2%B7%20FR-444)
![Tests](https://img.shields.io/badge/tests-400%2B%20passing-2EA043)

<img src="docs/screenshots/home.jpg" width="900" alt="NobuVision home screen">

</div>

---

## What it is

NobuVision gathers everything you watch, read and listen to in one library:
your Telegram channels, files on disk and web sources. It recognises every
title, fetches posters and plots, remembers where you stopped and plays it
with a built-in player. There is no server to run: the app does it all on
its own, on PC and on phone.

It is the successor of **NobuStream**: rewritten from scratch in Flutter,
native and multi-platform.

## Highlights

| | |
|---|---|
| 🎬 **One library for everything** | Films, series, anime, music, manga and books, split into *Watch / Read / Listen*, with filters by type, genre, decade and source. |
| 🧠 **Automatic recognition** | Posters, plots, cast and ratings from TMDB, AniList and iTunes. Episodes are grouped into series, and messy file names like `Film.2019.1080p.ITA.AC3` become proper titles. |
| ▶️ **Built-in player** | libmpv (media_kit): HLS, audio and subtitle tracks, resume from where you stopped, skip intro and outro (AniSkip / TheIntroDB), shuffle, mini-player. |
| ✈️ **Telegram, natively** | TDLib over FFI. Channels are indexed without downloading anything and stream with instant seeking through a local HTTP bridge. Supports multiple accounts and live updates when new files arrive. |
| 🌐 **Catalogue** | Browse and search what the web sources have, add titles to the library with one tap, or archive a whole catalogue to a Telegram channel (*Dump to Telegram*). |
| ⬇️ **Offline downloads** | A persistent queue with speed and ETA that resumes after closing the app, waits out a lost connection and retries later when a site doesn't answer. On Android it keeps going with the screen off. HLS videos are saved as a single `.mp4` with every audio track (ffmpeg). |
| 🔁 **Automatic channels** | Pick a site and one of your Telegram channels: every few hours the app looks at what was just added and uploads the new titles, episodes and manga chapters. An on/off switch for each channel. |
| 📖 **Manga from Telegram** | The `.cbz` chapters in your channels are grouped under their manga, in order, and open in the built-in reader. |
| 🎵 **Music** | The music in your channels is sorted by artist and album, with covers from the file tags, Deezer and iTunes. Favourites and playlists are shared with **NobuMusic**, the companion Android app. Whole albums from the **Internet Archive**. |
| 🔔 **New arrivals** | An *Arrivals* page and a notification when an automatic channel has uploaded something new. |
| 💽 **Upload from disk** | Recognises the films and series in a folder or on a hard drive and publishes them to your Telegram channel with their card, skipping what is already there. The original files are never deleted or moved. |
| 📨 **Copy between channels** | Copies the films, series and anime of another Telegram channel into yours, server-side: nothing is downloaded, no “Forwarded from”, every title gets its card and what you already have is skipped. |
| 🎵 **Music from archives** | Copy another channel’s music album by album; if it is locked inside .zip or .rar files the app opens them and uploads the songs as 320 kbps .mp3, with albums and covers. |
| 🗂️ **One channel per type** | Films, series, anime and animation each in their own Telegram channel: new arrivals are sorted automatically, misplaced titles are moved after you confirm. |
| 🤖 **Bots** | Ask Telegram bots for films, series, anime and music (DeezLoad: search by artist, album or track) and forward what they send to your channels, with cards, without duplicates and without “Forwarded from”. “Ask for all” and “Download the whole catalogue”: one at a time, skipping what you already have and keeping to the bot's limits. New releases and new bot files automatically. |
| 🪄 **Total check** | One button for all channels: removes duplicate files, puts each title in the channel for its type and queues missing episodes. It shows what it will do first, then acts on your yes. |
| 📤 **Telegram uploader** | Publishes each title with a rich card (rating, runtime, genres, director, cast, plot, TMDB link), splits large files into parts and can rewrite cards it already posted. |
| 📺 **On the TV** | Casts to DLNA TVs, has an Android TV mode with D-pad navigation and a remote control from your phone. |
| 💽 **Virtual drive** | Exposes the whole library as a Windows drive letter (WebDAV + rclone/WinFsp), with Jellyfin-style folder and file names. |
| 👥 **Profiles & sync** | Separate profiles for watched, favourites and positions. They sync between devices, together with the library, over Wi-Fi or through *Saved Messages* on Telegram. |
| 🤖 **Requests & bot** | A request page and a Telegram bot: someone asks for a title, and the app notifies them when it arrives. |
| 🌍 **5 languages** | Italian, English, German, Spanish and French, with a checker that keeps every key in sync. |

## Screenshots

<table>
  <tr>
    <td><img src="docs/screenshots/catalog.jpg" alt="Catalogue"></td>
    <td><img src="docs/screenshots/library.jpg" alt="Library"></td>
  </tr>
  <tr>
    <td align="center"><b>Catalogue</b>: browse web sources and archive to Telegram</td>
    <td align="center"><b>Library</b>: categories, types, genres, decades and sources</td>
  </tr>
</table>

## Download & install

Get the latest version from the **[Releases](../../releases/latest)** page.

### Windows 10 / 11 (64-bit)

1. Download **`NobuVision-Setup-<version>.exe`**.
2. Run it. The installer is not code-signed, so Windows may show
   *"Windows protected your PC"*: click **More info → Run anyway**.
3. Accept the administrator prompt (the app installs in *Program Files*)
   and follow the wizard (Italian or English).
4. Open **NobuVision** from the Start menu or the desktop shortcut.

From 0.4.21 on, the app tells you when a new version is out, downloads it and
installs it (by hand: **Settings → About → Check for updates**). From an older
version, run the new installer over the old one: library, profiles and
settings are kept. To uninstall, use *Settings → Apps* in Windows.

### Android 7.0+ / Android TV

1. Download **`NobuVision-<version>.apk`** on the phone (or copy it there).
2. Open it. The first time, Android asks to **allow installs from this
   source** (your browser or file manager): turn it on and go back.
3. Tap **Install**. Ignore the Play Protect warning, if any: the app is
   not on the Play Store, so Google doesn't know it.

On **Android TV**, install it with a file manager or `adb install NobuVision-<version>.apk`,
then turn on *TV mode* in Settings.

### First launch

The app works straight away with its web sources. For the rest, open
**Settings**:

| To get… | You need |
|---|---|
| Posters and plots of films and series | a free **TMDB API key** ([themoviedb.org](https://www.themoviedb.org/settings/api)) |
| Telegram channels | **`api_id` and `api_hash`** from [my.telegram.org](https://my.telegram.org), then log in with your phone number |
| Downloads as `.mp4` with audio (Windows) | **ffmpeg** on `PATH`, e.g. `winget install Gyan.FFmpeg` |
| The library as a drive letter (Windows) | **[WinFsp](https://winfsp.dev)** (rclone is already included) |

## Architecture

```
lib/
├── core/        app state, theme, i18n, paths, diagnostics
├── data/        drift/SQLite database (schema v8) and reactive repository
├── sources/     source registry, web sources, Telegram (TDLib), local files
├── metadata/    TMDB · AniList · iTunes providers with smart matching
├── player/      media_kit session, skip times, progress, mini-player
├── downloads/   HLS/direct downloader, ffmpeg, persistent queue
├── dump/        catalogue → Telegram archiver
├── cast/        DLNA discovery and control
├── vfs/         WebDAV server and drive mounting
├── profiles/    profiles and Telegram sync
├── remote/      phone-as-remote server
├── requests/    requests and Telegram bot
├── share/       signed (Ed25519) shared catalogues and updates
└── ui/          adaptive shell (sidebar / bottom bar / TV) and screens
```

Every source plugs into a single **`SourceRegistry`**. Adding one means
writing one class: search, browse, episodes and playback resolution then work
in the whole app without touching the UI.

## Building

**Requirements:** Flutter 3.44+, Visual Studio 2022+ with the C++ workload
(Windows), Android SDK 36 and NDK (Android). On Windows, turn on Developer Mode.

```powershell
flutter pub get
dart run build_runner build      # regenerates the drift database code
flutter test                     # 400+ tests
flutter build windows --release
flutter build apk --release --split-per-abi
```

The native binaries are **not in the repository** (they are large); put them in
these folders before building:

| Binary | Folder | How to get it |
|---|---|---|
| TDLib (`tdjson.dll` + OpenSSL/zlib) | `windows/tdlib/` | `tool/build_tdlib_windows.ps1` (builds from source via vcpkg) |
| TDLib for Android (`libtdjson.so`) | `android/app/src/main/jniLibs/<abi>/` | `tool/build_tdlib_android.ps1` |
| libmpv (full build with HLS) | `windows/libmpv/` | `libmpv-2.dll` from a complete mpv build |
| rclone (optional, virtual drive) | `windows/rclone/` | [rclone.org/downloads](https://rclone.org/downloads/) |
| ffmpeg (optional, `.mp4` downloads) | next to the exe or on `PATH` | [ffmpeg.org](https://ffmpeg.org/download.html) |

The Windows installer is built with Inno Setup from `installer/NobuVision.iss`.

## Configuration

Everything is set from **Settings** inside the app; no key is stored in the code:

- **TMDB API key**: for posters and plots of films and series (free at themoviedb.org).
- **Telegram `api_id` / `api_hash`**: from my.telegram.org. You type your phone number and code; the app never saves them.
- **Bot token** (optional): from @BotFather, for the requests bot.

## Credits

Many features from 0.2.0 onwards (channels read through their cards, split
files and multi-part films, requests and bot, Telegram archive, virtual drive,
sync between devices, profiles, remote, shared catalogue) come from the ideas
of **TeeJay**, the app by **KiraOkabe**. They were rewritten from scratch in
Dart; no TeeJay code (GPLv3) was copied.

Built on [Flutter](https://flutter.dev), [media_kit](https://github.com/media-kit/media-kit) / [mpv](https://mpv.io),
[TDLib](https://github.com/tdlib/td), [drift](https://drift.simonbinder.eu),
[TMDB](https://www.themoviedb.org), [AniList](https://anilist.co), [AniSkip](https://aniskip.com) and [TheIntroDB](https://theintrodb.org).
*This product uses the TMDB API but is not endorsed or certified by TMDB.*

## Disclaimer

NobuVision is a personal player and organiser: it hosts no content. Make sure
you have the right to access and download what you open with it.

---

<div align="center">
<sub>© 2026 Nobuscimmia. All rights reserved.</sub>
</div>
