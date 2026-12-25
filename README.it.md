[English](README.md) · **Italiano**

# WonderFlix

Client multipiattaforma Flutter per un server Jellyfin — app desktop per Windows e Linux, sito web, app per telefoni e tablet Android e app per la TV (Fire TV, Google TV, Android TV) — affiancato dal plugin server opzionale **WonderFlix Watch Party** (`.NET`).

WonderFlix funziona su Jellyfin **10.11.x** anche senza il plugin. Con il plugin installato si attivano automaticamente i watch party, le funzioni social, le richieste, le notifiche e gli strumenti per gli admin.

## Funzionalità

### Riproduzione e libreria
- **Riproduzione multipiattaforma:** riproduzione nativa con `media_kit`/libmpv su Windows e Linux, ExoPlayer/Media3 (con `libass`) su Android e Android TV, e player del browser (con `libass-wasm`) sul web — con riproduzione diretta e transcodifica automatica di riserva.
- **Controlli di riproduzione:** sottotitoli ASS/PGS/SRT, salta sigla/riassunto, anteprime trickplay, velocità di riproduzione, riproduzione automatica dell'episodio successivo e trailer dentro l'app (con plugin).
- **Libreria e scoperta:** cambio profilo (*"Chi guarda?"*), La mia lista, Saghe (collezioni, con plugin), Cronologia e scelta *"Che guardo stasera?"*.
- **Accesso e integrazioni:** Quick Connect e password, Discord Rich Presence, controlli multimediali di sistema (Windows SMTC, Linux MPRIS, Android mobile MediaSession) e aggiornamenti automatici in-app (con note di rilascio in inglese e italiano).

### Social e Watch Party *(con plugin)*
- **Watch party SyncPlay:** stanze pubbliche, solo amici e private con codice, con chat, reazioni e coda condivisa.
- **Amici e attività:** lista amici, cosa stanno guardando dal vivo e titoli visti dagli amici.
- **Match del film:** stanza di gruppo con voto sì/no per scegliere titoli che nessuno ha ancora visto e partire subito in un party privato.
- **Voti e consigli:** voti degli amici a fine party e nella scheda del titolo, più consigli tra amici.
- **Notifiche:** cassetta in-app, notifiche push Web Push e Android FCM.

### Richieste, calendario e amministrazione
- **Richieste e calendario *(con plugin)*:** richieste film e serie via Seerr, uscite in arrivo e calendario delle uscite da Sonarr e Radarr.
- **Segnalazioni e sottotitoli:** segnalazione problemi sui titoli *(con plugin)* e ricerca, download o caricamento di sottotitoli.
- **Recupero password e inviti *(con plugin)*:** recupero autonomo della password via Discord o email e link d'invito temporanei con scadenza opzionale dell'account.
- **Pannello admin:** sessioni attive, utenti e modifica di metadati e copertine, più Home su misura, download automatici con Radarr/Sonarr/Prowlarr e gestione dello spazio sul seedbox *(con plugin)*.

## Download e installazione

### Windows
Scarica `WonderFlix-Setup-X.Y.Z.exe` (e il file `.sha256` accanto) dalle [release su GitHub](https://github.com/davidesidoti/wonderflix/releases/latest). Si installa per il singolo utente in `%LocalAppData%\Programs\WonderFlix`, senza privilegi di amministratore, e si aggiorna da solo.

### Linux (AppImage)
L'app per Linux è un AppImage per PC x86_64: un solo file, niente installazione.

1. Scarica `WonderFlix-X.Y.Z-x86_64.AppImage` dall'ultima [release su GitHub](https://github.com/davidesidoti/wonderflix/releases/latest) (il file `.sha256` accanto serve a controllarlo: `sha256sum -c WonderFlix-X.Y.Z-x86_64.AppImage.sha256`).
2. Mettilo in una cartella tua, per esempio `~/Applications`, e rendilo eseguibile: `chmod +x WonderFlix-X.Y.Z-x86_64.AppImage` (o dal file manager: Proprietà → Permessi → "Eseguibile").
3. Doppio clic sul file. Al primo avvio WonderFlix compare nel menu delle applicazioni e da lì in poi si apre anche dal menu.

L'app si aggiorna da sola sostituendo il file, se la cartella è scrivibile: per questo meglio una cartella tua che `/opt`. Non serve il pacchetto libfuse2 (il runtime dell'AppImage ha la sua libfuse); se l'AppImage non parte per un errore di FUSE (per esempio in un container o senza `fusermount`), avviala da terminale con `APPIMAGE_EXTRACT_AND_RUN=1 ./WonderFlix-X.Y.Z-x86_64.AppImage`.

Per salvare l'accesso serve un portachiavi (KWallet o GNOME Keyring), presente di solito su KDE e GNOME. Per disinstallare: Impostazioni → **"Rimuovi dal menu"**, poi cancella il file.

Distribuzioni supportate (glibc 2.39 o più nuova): Ubuntu 24.04 e successive, Linux Mint 22+, Debian 13, Fedora 40+, openSUSE Tumbleweed, Arch e derivate (CachyOS, EndeavourOS, Manjaro). Ubuntu 22.04 e più vecchie no.

### Android (telefoni, tablet e TV)
- **Telefoni e tablet Android (`it.wonderflix.app`):** scarica [`https://hashvps.aiko.usbx.me/wonderflix/android.apk`](https://hashvps.aiko.usbx.me/wonderflix/android.apk) (o `WonderFlix-Android-X.Y.Z.apk` dall'ultima [release su GitHub](https://github.com/davidesidoti/wonderflix/releases/latest)). Guida passo passo in [`docs/INSTALLAZIONE-ANDROID.md`](docs/INSTALLAZIONE-ANDROID.md).
- **Fire TV / Google TV / Android TV (`it.wonderflix.tv`):** installazione con **Downloader** con il codice **`8025402`** o da `https://hashvps.aiko.usbx.me/wonderflix/tv.apk` (disponibile anche come `WonderFlix-TV-X.Y.Z.apk` nelle [release su GitHub](https://github.com/davidesidoti/wonderflix/releases/latest)). Guida passo passo in [`docs/INSTALLAZIONE-TV.md`](docs/INSTALLAZIONE-TV.md).

### Web
La build Flutter Web (Wasm) è servita direttamente dal server e funziona su browser desktop e mobile.

## Struttura

- `app/`: l'app Flutter (Windows, Linux, web, Android, Android TV); l'installer di Windows sta in `app/installer/`, lo script dell'AppImage in `app/linux/packaging/`.
- `plugin/`: il plugin Jellyfin **WonderFlix Watch Party** (`.NET`), documentazione dettagliata in [`plugin/README.md`](plugin/README.md).
- `docs/`: documentazione, spec e piani.

## Sviluppo

Requisiti: Flutter 3.47.x (stable; la CI fissa la 3.47.5); su Windows anche Visual Studio Build Tools (workload "Desktop development with C++" + componente "C++ ATL", richiesto da `flutter_secure_storage`) e Rust (richiesto da `smtc_windows`).

I comandi si lanciano da `app/`.

1. Copia `app/config/wonderflix.example.json` in `app/config/wonderflix.json` e inserisci l'indirizzo del server (il file è in `.gitignore`).
2. Avvia:

   ```bash
   flutter run -d windows --dart-define-from-file=config/wonderflix.json
   ```

Su Linux servono `clang cmake ninja-build pkg-config libgtk-3-dev libmpv-dev libsecret-1-dev libnotify-dev` (Ubuntu) o `clang cmake ninja pkgconf gtk3 mpv libsecret libnotify` (Arch); si avvia con `flutter run -d linux --dart-define-from-file=config/wonderflix.json` e l'AppImage si costruisce, dopo `flutter build linux --release --dart-define-from-file=config/wonderflix.json`, con `bash linux/packaging/build_appimage.sh X.Y.Z`. Un AppImage costruito in locale contiene le librerie del sistema su cui nasce: quelli da distribuire li fa la CI su Ubuntu 24.04.

Su Android ci sono due flavor: `--flavor mobile` (`it.wonderflix.app`) e `--flavor tv` (`it.wonderflix.tv`). Esempi:

```bash
flutter run --flavor mobile -d <id> --dart-define-from-file=config/wonderflix.json
flutter build apk --flavor mobile --release --dart-define-from-file=config/wonderflix.json  # app-mobile-release.apk
flutter build apk --flavor tv --release --dart-define-from-file=config/wonderflix.json      # app-tv-release.apk
```

Le build `release` e `profile` includono solo ARM (`armeabi-v7a` e `arm64-v8a`), mentre `debug` include anche `x86_64` per gli emulatori. Il file `app/android/app/src/mobile/google-services.json` (gitignored) serve solo per abilitare FCM su Android mobile; senza, le build di sviluppo compilano comunque.

Test: `flutter test` · Analisi: `flutter analyze` · Localizzazioni: `flutter gen-l10n`

Design: [`docs/superpowers/specs/`](docs/superpowers/specs/) · Piani: [`docs/superpowers/plans/`](docs/superpowers/plans/)

## Licenza

Rilasciato sotto licenza [GNU General Public License v3.0](LICENSE) (`GPL-3.0`).
