# WonderFlix

Client per il server Jellyfin WonderFlix: app desktop per Windows e Linux, sito web, app per telefoni e tablet Android e app per la TV (Fire TV, Android TV).

## Struttura

- `app/`: l'app Flutter (Windows, Linux, web, Android, Android TV); l'installer di Windows sta in `app/installer/`, lo script dell'AppImage in `app/linux/packaging/`.
- `plugin/`: il plugin Jellyfin "WonderFlix Watch Party", vedi `plugin/README.md`.
- `docs/`: documentazione, spec e piani.

## Linux: scaricare e avviare l'AppImage

L'app per Linux è un AppImage per PC x86_64: un solo file, niente installazione.

1. Scarica `WonderFlix-X.Y.Z-x86_64.AppImage` dall'ultima release su GitHub (il file `.sha256` accanto serve a controllarlo: `sha256sum -c WonderFlix-X.Y.Z-x86_64.AppImage.sha256`).
2. Mettilo in una cartella tua, per esempio `~/Applications`, e rendilo eseguibile: `chmod +x WonderFlix-X.Y.Z-x86_64.AppImage` (o dal file manager: Proprietà → Permessi → "Eseguibile").
3. Doppio clic sul file. Al primo avvio WonderFlix compare nel menu delle applicazioni e da lì in poi si apre anche dal menu.

L'app si aggiorna da sola sostituendo il file, se la cartella è scrivibile: per questo meglio una cartella tua che `/opt`. Non serve il pacchetto libfuse2 (il runtime dell'AppImage ha la sua libfuse); se l'AppImage non parte per un errore di FUSE (per esempio in un container o senza `fusermount`), avviala da terminale con `APPIMAGE_EXTRACT_AND_RUN=1 ./WonderFlix-X.Y.Z-x86_64.AppImage`.

Per salvare l'accesso serve un portachiavi (KWallet o GNOME Keyring), presente di solito su KDE e GNOME. Per disinstallare: Impostazioni → "Rimuovi dal menu", poi cancella il file.

Distribuzioni supportate (glibc 2.39 o più nuova): Ubuntu 24.04 e successive, Linux Mint 22+, Debian 13, Fedora 40+, openSUSE Tumbleweed, Arch e derivate (CachyOS, EndeavourOS, Manjaro). Ubuntu 22.04 e più vecchie no.

## Android (telefoni, tablet e TV)

- **Telefoni e tablet Android (`it.wonderflix.app`):** scarica `https://hashvps.aiko.usbx.me/wonderflix/android.apk` (o `WonderFlix-Android-X.Y.Z.apk` dall'ultima release su GitHub). Guida passo passo in [`docs/INSTALLAZIONE-ANDROID.md`](docs/INSTALLAZIONE-ANDROID.md).
- **Fire TV / Google TV / Android TV (`it.wonderflix.tv`):** installazione con Downloader da `https://hashvps.aiko.usbx.me/wonderflix/tv.apk`. Guida passo passo in [`docs/INSTALLAZIONE-TV.md`](docs/INSTALLAZIONE-TV.md).

## Sviluppo

Requisiti: Flutter 3.47.x (stable); su Windows anche Visual Studio Build Tools (workload "Desktop development with C++" + componente "C++ ATL", richiesto da flutter_secure_storage).

I comandi si lanciano da `app/`.

1. Copia `app/config/wonderflix.example.json` in `app/config/wonderflix.json` e inserisci l'indirizzo del server (il file è in `.gitignore`).
2. Avvia:

   ```bash
   flutter run -d windows --dart-define-from-file=config/wonderflix.json
   ```

Su Linux servono `clang cmake ninja-build pkg-config libgtk-3-dev libmpv-dev libsecret-1-dev libnotify-dev` (Ubuntu) o `clang cmake ninja pkgconf gtk3 mpv libsecret libnotify` (Arch); si avvia con `flutter run -d linux --dart-define-from-file=config/wonderflix.json` e l'AppImage si costruisce, dopo `flutter build linux --release --dart-define-from-file=config/wonderflix.json`, con `bash linux/packaging/build_appimage.sh X.Y.Z`. Un AppImage costruito in locale contiene le librerie del sistema su cui nasce: quelli da distribuire li fa la CI su Ubuntu 24.04.

Su Android ci sono due flavor: `--flavor mobile` (`it.wonderflix.app`) e `--flavor tv` (`it.wonderflix.tv`). Esempi: `flutter run --flavor mobile -d <id> --dart-define-from-file=config/wonderflix.json`, `flutter build apk --flavor mobile --release --dart-define-from-file=config/wonderflix.json` (`app-mobile-release.apk`) e `flutter build apk --flavor tv --release --dart-define-from-file=config/wonderflix.json` (`app-tv-release.apk`). Le build `release` e `profile` includono solo ARM (`armeabi-v7a` e `arm64-v8a`), mentre `debug` include anche `x86_64` per gli emulatori. Il file `app/android/app/src/mobile/google-services.json` (gitignored) serve solo per abilitare FCM su Android mobile; senza, le build di sviluppo compilano comunque.

Test: `flutter test` · Analisi: `flutter analyze` · Localizzazioni: `flutter gen-l10n`

Design: `docs/superpowers/specs/` · Piani: `docs/superpowers/plans/`
