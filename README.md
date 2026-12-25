**English** · [Italiano](README.it.md)

# WonderFlix

Cross-platform Flutter client for a Jellyfin server — desktop apps for Windows and Linux, a web app, an Android phone/tablet app, and a TV app (Fire TV, Google TV, Android TV) — paired with the optional Jellyfin server plugin **WonderFlix Watch Party** (`.NET`).

WonderFlix works on Jellyfin **10.11.x** even without the plugin. Installing the plugin automatically enables Watch Parties, social features, requests, notifications, and admin tools.

## Features

### Playback & Library
- **Cross-platform playback:** native playback via `media_kit`/libmpv on Windows and Linux, ExoPlayer/Media3 (with `libass`) on Android and Android TV, and the browser player (with `libass-wasm`) on Web — with direct play and automatic transcode fallback.
- **Rich playback controls:** ASS/PGS/SRT subtitles, skip intro/recap, trickplay seek previews, playback speed control, next-episode auto-play, and in-app trailers (with plugin).
- **Library & discovery:** multi-profile switching (*"Who's watching?"*), My List, Collections (Sagas, with plugin), Watch history, and the *"What should I watch tonight?"* picker.
- **Sign-in & integrations:** Quick Connect and password login, Discord Rich Presence, OS media controls (Windows SMTC, Linux MPRIS, Android mobile MediaSession), and automatic in-app updates (with English & Italian release notes).

### Social & Watch Party *(with plugin)*
- **SyncPlay Watch Parties:** public, friends-only, and private code rooms with chat, reactions, and a shared queue.
- **Friends & activity:** friend list, live watching activity, and recently watched by friends.
- **Movie Match:** group swipe-to-match room that picks titles nobody has seen yet and launches a private party with matches.
- **Ratings & recommendations:** end-of-party and per-title Friends' Ratings, plus Recommendations between friends.
- **Notifications:** in-app inbox, Web Push, and Android FCM push notifications.

### Requests, Calendar & Admin
- **Requests & schedule *(with plugin)*:** Seerr movie and series requests, upcoming releases, and a release calendar backed by Sonarr and Radarr.
- **Issue reports & subtitles:** report problems on titles *(with plugin)* and search, download, or upload subtitles.
- **Account recovery & invites *(with plugin)*:** self-service password recovery via Discord or email, and temporary invite links with optional account expiry.
- **Admin dashboard:** active sessions, users, and metadata/artwork editing, plus custom Home layout, automatic downloads with Radarr/Sonarr/Prowlarr, and seedbox storage management *(with plugin)*.

## Download & Installation

### Windows
Download `WonderFlix-Setup-X.Y.Z.exe` (and its `.sha256` checksum) from [GitHub Releases](https://github.com/davidesidoti/wonderflix/releases/latest). It installs per user in `%LocalAppData%\Programs\WonderFlix` without administrator rights and updates automatically.

### Linux (AppImage)
The Linux app is a single-file AppImage for x86_64 PCs — no installation required.

1. Download `WonderFlix-X.Y.Z-x86_64.AppImage` from the latest [GitHub Release](https://github.com/davidesidoti/wonderflix/releases/latest) (the companion `.sha256` file verifies it: `sha256sum -c WonderFlix-X.Y.Z-x86_64.AppImage.sha256`).
2. Place it in a folder you own, such as `~/Applications`, and mark it executable: `chmod +x WonderFlix-X.Y.Z-x86_64.AppImage` (or via your file manager: Properties → Permissions → "Executable").
3. Double-click the file. On first launch WonderFlix adds itself to your application menu so you can launch it from there afterwards.

WonderFlix updates itself by replacing the AppImage file if its folder is writable, so a folder in your home directory is better than `/opt`. `libfuse2` is not required (the AppImage runtime bundles its own libfuse); if launching fails with a FUSE error (for example inside a container or without `fusermount`), run it from a terminal with `APPIMAGE_EXTRACT_AND_RUN=1 ./WonderFlix-X.Y.Z-x86_64.AppImage`.

Saving your sign-in requires a keyring (KWallet or GNOME Keyring), typically preinstalled on KDE and GNOME. To uninstall: *Settings* → **Remove from the menu**, then delete the AppImage file.

Supported distributions (glibc 2.39 or newer): Ubuntu 24.04+, Linux Mint 22+, Debian 13, Fedora 40+, openSUSE Tumbleweed, and Arch and derivatives (CachyOS, EndeavourOS, Manjaro). Ubuntu 22.04 and older are not supported.

### Android (phones, tablets, and TV)
- **Android phones & tablets (`it.wonderflix.app`):** download [`https://hashvps.aiko.usbx.me/wonderflix/android.apk`](https://hashvps.aiko.usbx.me/wonderflix/android.apk) (or `WonderFlix-Android-X.Y.Z.apk` from the latest [GitHub Release](https://github.com/davidesidoti/wonderflix/releases/latest)). Step-by-step guide: [`docs/INSTALL-ANDROID.md`](docs/INSTALL-ANDROID.md).
- **Fire TV / Google TV / Android TV (`it.wonderflix.tv`):** install via **Downloader** using code **`8025402`** or `https://hashvps.aiko.usbx.me/wonderflix/tv.apk` (also available as `WonderFlix-TV-X.Y.Z.apk` in [GitHub Releases](https://github.com/davidesidoti/wonderflix/releases/latest)). Step-by-step guide: [`docs/INSTALL-TV.md`](docs/INSTALL-TV.md).

### Web
A Flutter Web (Wasm) build is served directly from the server and supports both desktop and mobile browsers.

## Repository Structure

- `app/`: Flutter application (Windows, Linux, Web, Android, Android TV); the Windows installer lives in `app/installer/` and the AppImage scripts in `app/linux/packaging/`.
- `plugin/`: **WonderFlix Watch Party** Jellyfin server plugin (`.NET`); detailed plugin documentation is in [`plugin/README.md`](plugin/README.md) (in Italian).
- `docs/`: documentation, design specs, and implementation plans.

## Development

Prerequisites: Flutter 3.47.x (stable; CI pins 3.47.5). On Windows you also need Visual Studio Build Tools ("Desktop development with C++" workload + "C++ ATL" component, required by `flutter_secure_storage`) and Rust (required by `smtc_windows`).

Run all Flutter commands from `app/`.

1. Copy `app/config/wonderflix.example.json` to `app/config/wonderflix.json` and set your server address (this file is gitignored).
2. Run on Windows:

   ```bash
   flutter run -d windows --dart-define-from-file=config/wonderflix.json
   ```

On Linux, install `clang cmake ninja-build pkg-config libgtk-3-dev libmpv-dev libsecret-1-dev libnotify-dev` (Ubuntu) or `clang cmake ninja pkgconf gtk3 mpv libsecret libnotify` (Arch). Run with `flutter run -d linux --dart-define-from-file=config/wonderflix.json`. To build the AppImage, first run `flutter build linux --release --dart-define-from-file=config/wonderflix.json`, then `bash linux/packaging/build_appimage.sh X.Y.Z`. A locally built AppImage bundles libraries from the host system; distributable AppImages are built by CI on Ubuntu 24.04.

On Android there are two flavors: `--flavor mobile` (`it.wonderflix.app`) and `--flavor tv` (`it.wonderflix.tv`). Examples:

```bash
flutter run --flavor mobile -d <id> --dart-define-from-file=config/wonderflix.json
flutter build apk --flavor mobile --release --dart-define-from-file=config/wonderflix.json  # app-mobile-release.apk
flutter build apk --flavor tv --release --dart-define-from-file=config/wonderflix.json      # app-tv-release.apk
```

`release` and `profile` builds include ARM only (`armeabi-v7a` and `arm64-v8a`), while `debug` also includes `x86_64` for emulators. `app/android/app/src/mobile/google-services.json` (gitignored) is only needed to enable FCM push notifications on Android mobile; without it, development builds still compile.

Tests: `flutter test` · Analysis: `flutter analyze` · Localizations: `flutter gen-l10n`

Internal design specs and implementation plans (in Italian): [`docs/superpowers/specs/`](docs/superpowers/specs/) · [`docs/superpowers/plans/`](docs/superpowers/plans/)

## License

Released under the [GNU General Public License v3.0](LICENSE) (`GPL-3.0`).
