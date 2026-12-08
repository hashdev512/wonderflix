# WonderFlix — app desktop per Linux

Data: 2026-12-08. Branch: `linux-port`.

## 1. Perché

L'utente è passato da Windows 11 a CachyOS (KDE Plasma, Wayland) e l'app desktop esiste solo per Windows. Serve una versione Linux per lui e per altri utenti, su distribuzioni non ancora note.

Oggi i file `*_io.dart` danno per scontato Windows: "io" vuol dire "Windows o Android TV". Le parti solo Windows sono:

| Parte | Su Windows | File |
|---|---|---|
| Runner nativo | `windows/runner` (istanza unica con mutex, AppUserModelID) | `app/windows/` |
| libmpv | `media_kit_libs_windows_video` | `pubspec.yaml` |
| Pannello media e tasti multimediali | SMTC (`smtc_windows`) | `core/media_session/smtc_media_session.dart` |
| Notifiche | `local_notifier` con AppUserModelID | `app/platform_startup_io.dart`, `features/inbox/windows_toasts_io.dart` |
| Discord | named pipe `\\.\pipe\discord-ipc-N` via `kernel32.dll` | `core/discord/windows_discord_pipe.dart` |
| Preferenza animazioni | `SystemParametersInfoW` via `user32.dll` | `core/system/windows_animation_pref.dart` |
| Cartella dei log | `%LocalAppData%\WonderFlix\logs`, aperta con `explorer.exe` | `core/logging/app_log.dart`, `features/settings/diagnostics.dart` |
| Aggiornamenti | scarica `WonderFlix-Setup-X.Y.Z.exe` e lo avvia con `/VERYSILENT` | `features/update/` |
| Diagnostica | riga "Windows: …" | `features/settings/diagnostics.dart` |
| Testi | «Come Windows» nelle animazioni | `l10n/app_*.arb` |
| Pacchetto e release | Inno Setup, job `release` su `windows-latest` | `installer/`, `.github/workflows/release.yml` |

Il resto funziona già su Linux: `window_manager`, `screen_retriever`, `file_selector`, `url_launcher`, `shared_preferences`, `flutter_secure_storage` (libsecret) e `media_kit_video` (anche lo schermo intero nativo).

## 2. Obiettivi, non obiettivi, anti-obiettivi

**Obiettivi**
- Un'app Linux x86_64 che fa tutto quello che fa quella Windows: player, watch party, Discord, notifiche, tasti multimediali, aggiornamenti (anche obbligatori, `min-version`).
- Un solo file da scaricare: **AppImage**, che parte su qualunque distribuzione recente senza installare niente.
- L'AppImage si aggiorna da sola, come l'installer su Windows.
- Windows resta identico: nessun cambio di comportamento.

**Non obiettivi**
- Flatpak, pacchetto AUR, `.deb`/`.rpm`: si potranno aggiungere dopo, partendo dalla stessa build.
- Linux ARM64.
- Icona nell'area di notifica (non c'è neanche su Windows).
- Ricordare la posizione della finestra su Wayland: Wayland non la dà ai programmi. Si ricorda solo la dimensione.

**Anti-obiettivi**
- Nessun `if (Platform.isLinux)` sparso nelle schermate: le differenze stanno nei file di piattaforma e nei provider, come oggi per Windows e la TV.
- Niente librerie native compilate da noi: per libmpv si usano i pacchetti di Ubuntu.

## 3. Distribuzioni supportate

La build si fa in CI su **Ubuntu 24.04** (glibc 2.39, libmpv 0.37 con `libmpv.so.2`). L'AppImage parte su distribuzioni con glibc 2.39 o più nuova: Ubuntu 24.04+, Mint 22+, Debian 13, Fedora 40+, openSUSE Tumbleweed, Arch e derivate (CachyOS, EndeavourOS, Manjaro).

Ubuntu 22.04 resterebbe fuori: ha libmpv 0.34 (`libmpv.so.1`) e ffmpeg 4.4. Si accetta.

Dal sistema servono solo cose presenti su ogni desktop: GTK 3, Mesa/driver grafici, libva, il loader di Vulkan, PipeWire/ALSA/libpulse. libsecret e libnotify sono nell'AppImage (§8.2); dal sistema servono i servizi con cui parlano: un portachiavi (KWallet o GNOME Keyring) per salvare l'accesso e un demone delle notifiche.

## 4. Runner Linux

`flutter create --platforms=linux .` crea `app/linux/`, poi:

- `BINARY_NAME` `wonderflix`, `APPLICATION_ID` **`it.wonderflix.WonderFlix`**: lo stesso ID dell'AppUserModelID di Windows. Su Wayland è l'`app_id` della finestra, e KDE e GNOME lo usano per trovare l'icona nel file `.desktop` dallo stesso nome (§8.3).
- **Istanza unica**: si toglie `G_APPLICATION_NON_UNIQUE` dal template. Una seconda istanza attiva la prima, che si porta in primo piano (`gtk_window_present`) ed esce, come il mutex su Windows.
- **Riavvio dopo l'aggiornamento**: con `--after-update=<pid>` il runner aspetta che quel processo sia uscito (al massimo 10 s, controllando `/proc/<pid>`) prima di registrarsi su D-Bus. Senza questa attesa la nuova versione troverebbe la vecchia ancora registrata, la attiverebbe e uscirebbe. Se dopo 10 s la vecchia è ancora viva, la nuova parte senza istanza unica (`G_APPLICATION_NON_UNIQUE`): una finestra della versione nuova si apre sempre.
- Sfondo `#0A0A0A` prima del primo fotogramma, e finestra mostrata solo quando è pronta (`window_manager`, come su Windows).
- Barra del titolo: quella del sistema (decorazioni del server su KDE). Si toglie la `GtkHeaderBar` che il template mette su GNOME, così la finestra ha lo stesso aspetto ovunque e lo schermo intero nativo non lascia barre.
- Icona della finestra dalle risorse dell'app (la stessa di Windows, in PNG).

## 5. Dipendenze

- `media_kit_libs_linux`: non contiene librerie, dice solo a `media_kit` di usare la libmpv del sistema. Per compilare serve `libmpv-dev`. Nell'AppImage libmpv è inclusa (§8.2).
- `dbus` (pacchetto Dart puro, di Canonical) per MPRIS (§6.1).
- `smtc_windows` e `media_kit_libs_windows_video` restano: hanno solo codice Windows e su Linux non compilano niente. `SMTCWindows` si chiama solo su Windows.
- `third_party/media_kit_video` (la copia con la correzione di ANGLE) resta: la parte Linux è quella originale.

## 6. Parti di piattaforma

`platform_startup_io.dart` sceglie per sistema: Android TV, Windows o Linux. Ogni parte qui sotto ha la sua versione Linux in un file proprio, come `windows_*.dart` oggi.

### 6.1 Pannello media: MPRIS

Su Linux il pannello media di sistema è MPRIS: il widget multimediale di Plasma, quello di GNOME, la schermata di blocco e i tasti multimediali della tastiera lo usano.

`MprisMediaSession implements MediaSession`, sul bus di sessione col nome `org.mpris.MediaPlayer2.wonderflix`, oggetto `/org/mpris/MediaPlayer2`:

- `org.mpris.MediaPlayer2`: `Identity` "WonderFlix", `DesktopEntry` "it.wonderflix.WonderFlix", `CanRaise` true. `Raise` porta la finestra in primo piano.
- `org.mpris.MediaPlayer2.Player`:
  - `Metadata`: `xesam:title` (titolo), `xesam:artist` (sottotitolo, es. "S1 E3 · Nome episodio"), `mpris:artUrl` (l'URL dell'immagine Jellyfin), `mpris:length`, `mpris:trackid`.
  - `PlaybackStatus`: Playing, Paused, Stopped. `Position` dalla timeline. Se la posizione data dal player si discosta di più di 1,5 s da quella prevista (salto, ripresa, watch party), segnale `Seeked` (in µs).
  - `CanGoNext` e `CanGoPrevious` da `setNextEnabled` e `setPreviousEnabled`. `CanPlay`, `CanPause` e `CanControl` true. `CanSeek` false, perché `MediaButton` non ha il salto.
  - `Play`, `Pause`, `Next`, `Previous` e `Stop` diventano i `MediaButton` corrispondenti. `PlayPause` diventa play o pause secondo lo stato attuale.
- `clear()` mette Stopped e svuota i metadati. Il nome resta registrato fino a `dispose()`.
- `handlesMediaKeys` è true: su KDE e GNOME i tasti multimediali arrivano al player MPRIS attivo.
- Se il bus di sessione non c'è, si torna a `NoopMediaSession`, come quando SMTC non si avvia.

### 6.2 Notifiche

`local_notifier` su Linux usa libnotify e gestisce già il clic sulle azioni. `setup` prende `appName: 'WonderFlix'`. Su Linux la libreria non dà mai il motivo della chiusura, quindi ogni notifica chiusa smette di essere ascoltata (su Windows solo quelle chiuse dall'utente). L'AppUserModelID serve solo a Windows. `windows_toasts*.dart` diventa `desktop_toasts*.dart`, perché lo stesso codice serve ai due sistemi.

### 6.3 Discord

`UnixDiscordPipe implements DiscordPipe`, con le funzioni di libc via FFI (`socket`, `connect`, `close`, e `send` e `recv` con `MSG_DONTWAIT`; tutte `isLeaf` tranne `connect`, così `errno` è affidabile). Così l'interfaccia resta sincrona e non bloccante, come quella di Windows: con il buffer del socket pieno (Discord bloccato che non legge) `send` dà `EAGAIN`, la scrittura lancia `DiscordPipeException` e la connessione si riapre, invece di fermare il thread dell'interfaccia.

Cartelle in cui si cerca `discord-ipc-0..9`, in quest'ordine:
- la cartella base: `$XDG_RUNTIME_DIR`, altrimenti `$TMPDIR`, `$TMP`, `$TEMP`, `/tmp`;
- `<base>/app/com.discordapp.Discord/` (Discord Flatpak);
- `<base>/snap.discord/` (Discord Snap).

La lista dei percorsi è una funzione pura, provata nei test.

### 6.4 Preferenza delle animazioni

Il motore Flutter per Linux legge `org.gnome.desktop.interface enable-animations` tramite il portale (`fl_settings_portal`) e la passa a `MediaQuery.disableAnimations`. Su questo PC il portale di KDE la espone (provato: `true`).

Su Linux `createAnimationPreference()` restituisce quindi una preferenza che segue `MediaQuery.disableAnimations`, senza FFI. Da provare a mano: con "Velocità delle animazioni" di Plasma su "Istantanea" il portale deve dire `false`.

Testi: la voce «Come Windows» diventa **«Come il sistema»** / "Same as system" su Linux, con il suggerimento adattato. Su Windows resta com'è.

### 6.5 Log e cartelle

- Log: `$XDG_STATE_HOME/wonderflix/logs` (di default `~/.local/state/wonderflix/logs`), con `logs-<profilo>` per i profili di sviluppo come su Windows.
- "Apri cartella dei log": `xdg-open <cartella>` al posto di `explorer.exe`.
- `logsDirectory()` sceglie in base al sistema; i test passano l'ambiente come oggi (`env:`).

### 6.6 Diagnostica

La riga "Windows: …" diventa "Linux: <PRETTY_NAME di /etc/os-release> · <XDG_CURRENT_DESKTOP> · <wayland|x11>", ad esempio "Linux: CachyOS · KDE · wayland". `Platform.operatingSystemVersion` su Linux dà solo la versione del kernel, che si aggiunge in fondo.

### 6.7 Finestra

`window_setup.dart`: su Wayland (`XDG_SESSION_TYPE=wayland`) si ricorda e si rimette solo la dimensione. La posizione la decide il compositor. Su X11 si comporta come Windows.

### 6.8 Portachiavi

`flutter_secure_storage` su Linux ha bisogno di un servizio Secret Service (KWallet, GNOME Keyring). Senza, l'accesso a Jellyfin non si salva. Durante l'implementazione si verifica cosa succede oggi in quel caso. Il comportamento atteso è un messaggio chiaro ("serve un portachiavi: KWallet o GNOME Keyring") e niente crash.

### 6.9 Decodifica hardware

Si usa lo stesso `hwdec=auto-safe`: su Linux mpv sceglie VA-API (AMD/Intel) o NVDEC (NVIDIA). Il PC dell'utente ha una Radeon RX 9070 (VA-API con Mesa). Da provare a mano con un 4K HEVC/AV1: nel log di mpv deve comparire `vaapi`.

## 7. Aggiornamenti

### 7.1 File della release

Ogni release ha anche `WonderFlix-X.Y.Z-x86_64.AppImage` e `WonderFlix-X.Y.Z-x86_64.AppImage.sha256`.

`parseRelease` prende il bersaglio (`UpdateTarget { windows, linux, tv }`) al posto di `tv: bool` e cerca il file giusto. Una release senza AppImage, come tutte quelle fino alla 0.42.x, per Linux non conta, come le release senza APK per la TV.

### 7.2 Installazione

Il runtime dell'AppImage mette in `$APPIMAGE` il percorso del file e in `$APPDIR` la cartella montata. Le due variabili passano a tutti i processi figli: avviata da un terminale dentro un'altra AppImage (es. un IDE), l'app vedrebbe quelle dell'altra, e riscriverebbe il collegamento nel menu (§8.3) o rinominerebbe l'aggiornamento sopra quel file. Quindi l'app gira da un'AppImage solo se `APPIMAGE` e `APPDIR` ci sono, l'eseguibile (`Platform.resolvedExecutable`) sta dentro `APPDIR` (risolto) e in `APPDIR` c'è `it.wonderflix.WonderFlix.desktop` (lo mette lo script del pacchetto, §8.1). La scelta è una funzione pura, provata nei test (`core/system/running_appimage.dart`).

Il flusso:

1. Il download va nella cache dell'utente, `$XDG_CACHE_HOME/wonderflix/updates` (solo se è un percorso assoluto) o altrimenti `~/.cache/wonderflix/updates`, e non nella `/tmp` condivisa con gli altri utenti (Windows e TV restano nella cartella temporanea). Si verifica lo SHA-256 come oggi. La pulizia dei file vecchi tocca solo quella cartella: mai la cartella dell'AppImage, dove c'è il file in uso, col nome di una versione più vecchia.
2. "Aggiorna": copia accanto a `$APPIMAGE` come `.wonderflix-update.part` (stesso filesystem: la rinomina dopo è atomica), verifica di nuovo lo SHA-256 della copia con quello del file `.sha256` (se non torna, il `.part` si cancella e l'aggiornamento non va avanti), `chmod 755`, rinomina sopra `$APPIMAGE`.
3. Poi avvia `$APPIMAGE --after-update=<pid>` (staccato) ed esce con `exit(0)`. Il runner della nuova versione aspetta l'uscita della vecchia (§4). Se la copia o la rinomina falliscono, il `.part` si cancella e il file in uso resta intatto.

Il file mantiene lo stesso percorso: il collegamento nel menu (§8.3) resta valido, anche se il nome contiene ancora la versione vecchia. Si accetta: il menu mostra "WonderFlix", non il nome del file.

Quando non si aggiorna da sola:
- `$APPIMAGE` non c'è (sviluppo, `flutter run`, build estratta): nessun controllo degli aggiornamenti, come in debug su Windows.
- La cartella non è scrivibile (es. `/opt`): l'aggiornamento si mostra lo stesso, ma "Aggiorna" apre la pagina della release nel browser. Per un aggiornamento obbligatorio, la schermata di blocco ha lo stesso pulsante.
- La sostituzione non riesce (rinomina negata, `EPERM`/`EBUSY`, copia non valida): per quella versione si passa allo stesso caso manuale, senza riprovare, così un aggiornamento obbligatorio non resta in un giro senza uscita. Una versione più nuova si riprova a installare da sola. Anche col download fallito, la schermata di blocco su Linux ha "Apri la pagina della release" accanto a "Riprova".

## 8. Pacchetto AppImage

### 8.1 Build

Nuovo job `linux` in `release.yml`, su `ubuntu-24.04`:

1. Pacchetti: `clang cmake ninja-build pkg-config libgtk-3-dev libmpv-dev libsecret-1-dev libnotify-dev`.
2. Configurazione dai Secrets, come gli altri job.
3. `flutter build linux --release --dart-define-from-file=config/wonderflix.json`.
4. AppDir (script `app/linux/packaging/build_appimage.sh`, usabile anche in locale):
   - `usr/bin/`: il bundle di Flutter (`wonderflix`, `lib/`, `data/`);
   - `it.wonderflix.WonderFlix.desktop`, icona 256 px, `AppRun`;
   - le librerie con `linuxdeploy` (§8.2).
5. `appimagetool` con il **runtime statico** (type2-runtime): non serve libfuse2, che Ubuntu 24.04 e Fedora non installano più.
6. SHA-256 e caricamento nella bozza della release, come l'APK.

Versioni fisse per `linuxdeploy` e `appimagetool`, con checksum verificato nello script.

`ci.yml`: si aggiunge `flutter build linux --release` su Ubuntu, così una modifica che rompe Linux si vede prima della release.

### 8.2 Librerie incluse

`linuxdeploy` copia libmpv e le sue dipendenze (ffmpeg, libass, libplacebo…) e salta quelle della sua lista di esclusione (glibc, libGL, X11, ecc.). In più si escludono a mano, perché vanno prese dal sistema:
- GTK 3, GLib, Cairo, Pango: devono essere quelle del tema del desktop;
- libva, libva-drm, libdrm, libvulkan: devono andare d'accordo con i driver del sistema, se no VA-API non parte.

libsecret e libnotify invece sono incluse: sono client D-Bus (protocolli stabili) e i plugin di Flutter le chiedono come `NEEDED`, quindi su un sistema che non le ha l'app si fermerebbe prima di `main()`. Incluse, al massimo manca il servizio (portachiavi, notifiche) e l'app lo dice.

Al contrario, `libjack.so.0` è nella lista di esclusione di linuxdeploy ma si include lo stesso (`--library`): libavdevice di Ubuntu la chiede, e Arch e Fedora minimali non l'hanno (con PipeWire arriva solo con `pipewire-jack`). WonderFlix non usa mai JACK.

La CI estrae l'AppImage e fa girare `ldd` su tutti i suoi ELF dentro container `archlinux:latest` e `fedora:latest` con solo un desktop minimale (GTK 3, Mesa/libglvnd, libva, loader di Vulkan, PipeWire/ALSA/libpulse): una libreria "not found" ferma la CI (`app/linux/packaging/check_appimage_libs.sh`).

Dimensione attesa: 80–100 MB. Da misurare e riportare nel piano.

### 8.3 Integrazione col desktop

Un AppImage da solo non compare nel menu. A ogni avvio da AppImage l'app scrive, solo se mancano o sono cambiati:
- `~/.local/share/applications/it.wonderflix.WonderFlix.desktop` con `Exec="<$APPIMAGE>" %U`, `Icon=it.wonderflix.WonderFlix`, `StartupWMClass=it.wonderflix.WonderFlix`;
- l'icona in `~/.local/share/icons/hicolor/256x256/apps/it.wonderflix.WonderFlix.png`.

Senza il file `.desktop` Plasma non mostra l'icona nella barra delle applicazioni e il widget media non trova l'app (`DesktopEntry`, §6.1). Se l'AppImage viene spostata, il prossimo avvio aggiorna il percorso.

Disinstallare: nelle impostazioni (sezione della diagnostica) c'è "Rimuovi dal menu", che cancella i due file sopra; poi si cancella il file AppImage. Senza questo pulsante resterebbero file orfani. Finché si riapre l'AppImage, i file vengono riscritti: il pulsante lo dice.

## 9. Documenti

- `CLAUDE.md`: comandi Linux (run, build release, AppImage), dipendenze del sistema, Flutter in `~/development/flutter`.
- `docs/RELEASING.md`: il job Linux, e una sezione Linux della checklist di prova a mano (avvio dal menu, istanza unica, widget media di Plasma, tasti multimediali, Discord, notifiche, aggiornamento da una versione vecchia, decodifica VA-API).
- `README`: come si scarica e si avvia l'AppImage (`chmod +x`, doppio clic).

## 10. Test

Unit test (girano anche in CI su Windows: niente FFI o D-Bus veri):
- MPRIS: mappatura stato→`PlaybackStatus`, metadati→dizionario xesam, metodi→`MediaButton` (`PlayPause` nei due stati). Il bus è finto.
- Discord: lista dei percorsi per vari ambienti (`XDG_RUNTIME_DIR` presente o assente, Flatpak, Snap).
- `parseRelease` con i tre bersagli, e release senza AppImage.
- `logsDirectory` su Linux con e senza `XDG_STATE_HOME`.
- Contenuto del file `.desktop`, con percorsi con spazi.
- Riga di diagnostica da un `os-release` d'esempio.
- Scelta della cartella dell'aggiornamento e caso "non scrivibile".

Prove a mano: la checklist Linux di §9, sul PC dell'utente (CachyOS, KDE, Wayland), più un avvio dell'AppImage in una macchina virtuale Ubuntu 24.04 pulita.

## 11. Rischi

- **libva nell'AppImage**: se finisce dentro per errore, VA-API non parte con i driver del sistema. È coperto dall'esclusione di §8.2 e dalla prova di §6.9.
- **Portale delle animazioni su KDE**: se "Istantanea" non arriva come `false`, si legge `AnimationDurationFactor` da `~/.config/kdeglobals` (0 = niente animazioni).
- **Video su Wayland**: `media_kit_video` su Linux disegna con una texture GL. Va provato con il player, lo schermo intero e il passaggio tra episodi, come per lo sfarfallio già visto su Windows.
- **Istanza unica e aggiornamento**: la corsa tra la vecchia e la nuova istanza è gestita da `--after-update` (§4). Da provare con un aggiornamento vero tra due build.
