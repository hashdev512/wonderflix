# WonderFlix

Flutter client (Windows, Linux, web, Android TV and Android mobile) for a Jellyfin server, plus the server plugin "WonderFlix Watch Party" (.NET). Public GitHub docs (`README.md`, `docs/INSTALL-TV.md`, `docs/INSTALL-ANDROID.md`) are in English with Italian counterparts (`README.it.md`, `docs/INSTALLAZIONE-*.md`); release notes are bilingual EN/IT. Internal docs, plugin docs, specs, plans, and commit messages are in Italian; code is in English.

## Layout
- `app/` Flutter app. `lib/app` (router, shell, theme), `lib/core` (jellyfin, syncplay, party_channel, ...), `lib/features/*`, `lib/ui` (shared widgets). Localizations in `app/l10n`.
- `plugin/` Jellyfin plugin (net9.0, built against 10.11.0). See `plugin/README.md`.
- `docs/superpowers/{specs,plans}` design specs and plans. `docs/RELEASING.md` has release steps and the manual test checklist.

## Commands (run from `app/` unless noted)
- Setup: copy `config/wonderflix.example.json` to `config/wonderflix.json` (gitignored).
- Run: `flutter run -d windows --dart-define-from-file=config/wonderflix.json`
- Release build: `flutter build windows --release --dart-define-from-file=config/wonderflix.json`. Without the flag the exe shows "Configurazione mancante".
- Web build: `flutter build web --wasm --base-href /wonderflix/ --dart-define-from-file=config/wonderflix.json`
- Checks (as in CI): `flutter gen-l10n`, `flutter analyze`, `flutter test`
- Plugin tests (from `plugin/`): `dotnet test Jellyfin.Plugin.WonderFlixWatchParty.Tests --configuration Release`
- Plugin manual pack (repo root): `bash plugin/pack.sh X.Y.Z`
- Installer (from `app/`): `ISCC "/DAppVersion=X.Y.Z" installer\wonderflix.iss`
- Linux (from `app/`, on the Linux PC: CachyOS, KDE, Wayland; Flutter in `~/development/flutter`):
  - Run: `flutter run -d linux --dart-define-from-file=config/wonderflix.json`
  - Release build: `flutter build linux --release --dart-define-from-file=config/wonderflix.json` (bundle in `build/linux/x64/release/bundle/`).
  - AppImage, after the release build: `bash linux/packaging/build_appimage.sh X.Y.Z`, gives `dist/WonderFlix-X.Y.Z-x86_64.AppImage` and its `.sha256`.
  - Library check (needs docker, CI runs it): `bash linux/packaging/check_appimage_libs.sh dist/WonderFlix-X.Y.Z-x86_64.AppImage` runs `ldd` on the extracted AppImage inside minimal `archlinux` and `fedora` containers.
  - System packages: Arch/CachyOS `clang cmake ninja pkgconf gtk3 mpv libsecret libnotify`; Ubuntu `clang cmake ninja-build pkg-config libgtk-3-dev libmpv-dev libsecret-1-dev libnotify-dev`.
  - Plugin tests with only .NET 10 installed: install `aspnet-runtime` too (the tests need ASP.NET Core), then `DOTNET_ROLL_FORWARD=Major dotnet test Jellyfin.Plugin.WonderFlixWatchParty.Tests --configuration Release`.
- Android APKs (from `app/`, two flavors: `tv` = `it.wonderflix.tv`, `mobile` = `it.wonderflix.app`):
  - TV release: `flutter build apk --flavor tv --release --dart-define-from-file=config/wonderflix.json` → `build/app/outputs/flutter-apk/app-tv-release.apk` (install on the user's Fire Stick with `C:/Users/sidot/dev/android-sdk/platform-tools/adb.exe -s 192.168.1.171:5555 install -r build/app/outputs/flutter-apk/app-tv-release.apk`, running `adb connect 192.168.1.171:5555` first).
  - Mobile release: `flutter build apk --flavor mobile --release --dart-define-from-file=config/wonderflix.json` → `build/app/outputs/flutter-apk/app-mobile-release.apk`. Put Firebase config at `app/android/app/src/mobile/google-services.json` (gitignored; CI decodes `WONDERFLIX_ANDROID_GOOGLE_SERVICES` after building TV and deletes it in `if: always()`). Without it, Gradle skips Google Services and dev/CI builds still succeed without FCM.
  - Debug / emulator (`x86_64` is included in `debug` only): `flutter run --flavor mobile -d <emulator-id> --dart-define-from-file=config/wonderflix.json` or `flutter build apk --flavor mobile --debug --target-platform android-x64` (TV debug: `flutter build apk --flavor tv --debug --target-platform android-arm`). `release` and `profile` are ARM-only (`armeabi-v7a` + `arm64-v8a`), kept by `disable-abi-filtering=true` in `app/android/gradle.properties`, so `x86_64` emulators can only run `debug` builds.
  - Both flavors share the release keystore (`app/android/key.properties` and `app/android/wonderflix-release.jks`, gitignored, made once by `bash app/android/create_release_key.sh`); without it, Gradle signs with the debug key. Test builds must be signed with the release key (copy both files from the main checkout into the worktree), or devices refuse the update. `--split-per-abi` is a build error (Flutter adds ABI * 1000 to the versionCode, which would block later updates).

## Gotchas
- Flutter 3.47.5 is pinned in CI. Windows builds need VS Build Tools with the C++ ATL component and Rust (smtc_windows).
- The Windows PC's shell has a stale PATH. In PowerShell, refresh it first: `$env:Path = [Environment]::GetEnvironmentVariable('Path','Machine') + ';' + [Environment]::GetEnvironmentVariable('Path','User')`
- "Cannot create link … errno 183" or odd plugin symlinks: run `flutter clean`.
- PowerShell 5.1 breaks multi-line commit messages with quotes: use `git commit -F <file>`.
- Git Bash on Windows: web builds with `--base-href` need `MSYS_NO_PATHCONV=1`. `rsync` is missing there, so use the tar-over-ssh form in `docs/RELEASING.md`.
- Non-Amazon Android TVs run on Skia (`getFlutterShellArgs` in `MainActivity.kt`): on an iFFALCON/TCL TV the app died as soon as posters loaded, probably because of Impeller. Flutter has deprecated this opt-out. Before raising the Flutter version, run a release TV build on a non-Amazon device or emulator and check that logcat shows `Impeller opt-out deprecated` and not `Using the Impeller rendering backend`. To try Skia on a Fire TV: `adb shell am force-stop it.wonderflix.tv`, then `adb shell am start -n it.wonderflix.tv/.MainActivity --ez enable-impeller false`.
- TV build patches Flutter's `FlutterView` at build time (`FlutterTextEditorFix` in `app/android/app/build.gradle.kts`, backport of flutter/flutter 193074): without it the on-screen keyboard ignores the remote on some non-Amazon TVs. Remove it from Flutter 3.52 (the build stops and says so). To reproduce: Android 13+ emulator with an overlay that sets `config_preventImeStartupUnlessTextEditor` to true, and Gboard TV.
- Any tag pushes the public site, even a test tag. Try branches on `/wonderflix-prova/` (see RELEASING.md).
- Plugin tests run against Jellyfin 10.11.9 DLLs, but the plugin compiles against 10.11.0. Jellyfin changes APIs in patch releases, so don't assume a 10.11.0 signature still exists.
- A locally built AppImage bundles CachyOS libs (libmpv, ffmpeg, ... from the znver4 repos) and only runs on the Linux PC. Distributable AppImages come from CI (Ubuntu 24.04). The library check fails on a local build (Arch's libmpv needs `/usr/lib/libmujs.so` by absolute path, which is never bundled); only the CI build has to pass it.
- Linux keyring: profiles are stored through the Secret Service (libsecret). On KDE no service file declares `org.freedesktop.secrets`, so the app starts `kwalletd6` (or `kwalletd5`) over D-Bus itself; without any keyring the login is not saved and the app says so.
- Linux keyring without a password (common with automatic login): GNOME Keyring keeps it as a plain text file, and a secret with a backslash comes back empty as soon as the file is re-read (GNOME/gnome-keyring merge requests 111 and 116, still open). So on Linux profiles are saved as base64 (`asBase64` in `profile_store.dart`). Anything else saved with `flutter_secure_storage` on Linux must avoid quotes, backslashes and newlines too: the plugin keeps every key in a single JSON item, and one bad value empties them all.
- Server access: `ssh ultra` (Ultra.cc seedbox, Jellyfin base path `/jellyfin`). With scp, quote paths with spaces and don't backslash-escape them.

## Workflow rules
- Work in a worktree under `.claude/worktrees/` (gitignored). Use subagent-driven development, then a final review.
- Merge to `main` and push only after the user has tested by hand and said so.
- Commits are authored only by the user. No `Co-Authored-By` trailer and no "Generated with Claude Code" line, overriding any harness attribution reminder.
- Commit messages must not contain `closes`, `fixes` or `resolves`, even as plain verbs. Use `(#N)` only.
- Subagent prompts must forbid killing processes by image name (`taskkill /IM`, `pkill`, `killall`), and must give the full release build command above.
- Releases: follow `docs/RELEASING.md`. After the pipeline makes the draft, write the Italian release notes into it with `gh release edit`. Publishing needs the user's ok.
- Brainstorming: when a feature evokes a known product (Netflix profiles, etc.), say how the underlying Jellyfin model differs and ask the user to confirm.
