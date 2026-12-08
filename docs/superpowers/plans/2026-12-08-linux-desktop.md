# App desktop per Linux — Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** La spec: WonderFlix per Linux x86_64 come AppImage che si aggiorna da sola, con MPRIS, Discord, notifiche, log e integrazione col menu; Windows invariato.

**Architecture:** Un runner GTK (`app/linux/`) con istanza unica. Le differenze di sistema passano da un `HostPlatform` iniettabile, così i test girano uguali su Windows (CI) e Linux. Ogni parte solo Windows ha la sua versione Linux in un file proprio: `mpris_media_session.dart`, `unix_discord_pipe.dart`, `desktop_entry.dart`, e così via. L'AppImage si costruisce con uno script (`app/linux/packaging/build_appimage.sh`) usato sia in CI (Ubuntu 24.04) sia in locale.

**Tech Stack:** Flutter 3.47.5, flutter_riverpod 3.x, media_kit + `media_kit_libs_linux`, `dbus` (Dart), `ffi` (libc), linuxdeploy, appimagetool (runtime statico), GitHub Actions.

**Spec:** `docs/superpowers/specs/2026-12-08-linux-desktop-design.md`. Leggila prima di ogni task: i § qui sotto sono i suoi.

## Global Constraints

- Worktree `/home/hash/Documents/projects/wonderflix/.claude/worktrees/linux-port` (branch `linux-port`), comandi Flutter da `app/`. Flutter è in `~/development/flutter/bin` (già nel PATH di zsh e fish). `app/config/wonderflix.json` è già copiato nel worktree.
- Si lavora su CachyOS (KDE, Wayland). Windows non si compila qui: lo verifica la CI (`windows-latest`). Quindi:
  - niente `import 'dart:io'` nuovi nei file condivisi con il web (seguire lo schema `*_io.dart` / `*_web.dart` esistente);
  - il codice Windows esistente non si tocca, salvo spostarlo dietro la scelta di piattaforma.
- I test non devono dipendere dal sistema su cui girano: la CI fa `flutter test` su Windows. Piattaforma, ambiente (`Map<String, String>`), file system e processi si passano come parametri o provider; niente `Platform.isLinux` letto direttamente nella logica testata.
- Controlli di ogni task: `flutter analyze` (nessun problema), `flutter test` dei file toccati più i test del task. L'ultimo task fa girare `flutter test` intero.
- Build release Linux, comando completo: `flutter build linux --release --dart-define-from-file=config/wonderflix.json` (da `app/`). Senza il flag l'app mostra "Configurazione mancante". Su Windows, per riferimento: `flutter build windows --release --dart-define-from-file=config/wonderflix.json`.
- Testi nuovi in `app/l10n/app_it.arb` e `app/l10n/app_en.arb`, poi `flutter gen-l10n`.
- Codice in inglese, commenti e commit in italiano (`feat(app): …`, `build(app): …`, `ci: …`, `docs: …`). Commit senza `Co-Authored-By` né "Generated with"; mai `closes`, `fixes`, `resolves`. Messaggio in un file, `git commit -F <file>`. Prima di committare, `git checkout -- app/windows/flutter/` se Flutter ha rigenerato quei file senza motivo.
- `dart format` solo sulle righe che cambi.
- **Mai fermare processi per nome d'immagine** (`pkill`, `killall`, `taskkill /IM`): solo per PID, solo processi avviati da te.
- Niente push senza l'ok dell'utente: la CI su Windows si fa partire spingendo il branch `linux-port`, solo quando l'utente lo dice. Mai tag: un tag pubblica il sito.
- Per le API di librerie nuove (`dbus`, `media_kit_libs_linux`, linuxdeploy, appimagetool) controlla la documentazione attuale (Context7 o la pagina del progetto), non la memoria.

## Review Focus

1. **Aggiornamento che distrugge l'AppImage in uso.** La pulizia degli installer vecchi deve toccare solo `/tmp/WonderFlix`, mai la cartella di `$APPIMAGE`. Se copia o rinomina falliscono, il file in uso resta intatto e il `.part` sparisce. Task 6.
2. **Corsa tra la vecchia e la nuova istanza** dopo l'aggiornamento: senza `--after-update` la nuova attiva la vecchia ed esce. Task 1 e 6.
3. **Test che dipendono dal sistema** (passano su Linux, falliscono sulla CI Windows, o viceversa). Tutti i task.
4. **Windows cambiato per sbaglio**: SMTC, notifiche, pipe di Discord, log in `%LocalAppData%`, installer `/VERYSILENT`, «Come Windows». Tutti i task.
5. **Librerie di sistema finite nell'AppImage** (GTK, libva, libdrm, libvulkan, libsecret, libnotify): rompono il tema o la decodifica hardware. Task 8.
6. **MPRIS**: `PlayPause` nello stato sbagliato, metadati con tipi D-Bus sbagliati (Plasma li ignora in silenzio), nome sul bus non liberato in `dispose`. Task 4.

---

### Task 1: Runner Linux e libmpv

Spec §4, §5.

**Files:**
- Create: `app/linux/` (da `flutter create --platforms=linux --org it.wonderflix --project-name wonderflix .`, poi modificato)
- Modify: `app/linux/CMakeLists.txt` (`BINARY_NAME` `wonderflix`, `APPLICATION_ID` `it.wonderflix.WonderFlix`)
- Modify: `app/linux/runner/my_application.cc`, `app/linux/runner/main.cc`
- Create: `app/assets/brand/app_icon.png` (256×256, il fotogramma da 256 di `windows/runner/resources/app_icon.ico`; estrailo con uno script Dart usa e getta e il pacchetto `image`, non committare lo script)
- Modify: `app/pubspec.yaml` (`media_kit_libs_linux`), `app/pubspec.lock`

- [ ] **Step 1:** `flutter create` come sopra. Controlla che non cambi niente fuori da `app/linux/` (a parte `.metadata` se serve) e annulla il resto.
- [ ] **Step 2:** Aggiungi `media_kit_libs_linux` (ultima versione compatibile; controlla su pub.dev). `flutter pub get`.
- [ ] **Step 3:** `my_application.cc`:
  - togli `G_APPLICATION_NON_UNIQUE`. In `activate`, se la finestra esiste già, `gtk_window_present` ed esci;
  - togli il ramo della `GtkHeaderBar`: sempre `gtk_window_set_title(window, "WonderFlix")` e barra del sistema;
  - sfondo `#0A0A0A` prima del primo fotogramma, e icona da `data/flutter_assets/assets/brand/app_icon.png` (`gtk_window_set_icon_from_file`);
  - finestra nascosta finché `window_manager` non la mostra (vedi il README di `window_manager` per Linux: `gtk_widget_show` va tolto/spostato come indicato lì).
- [ ] **Step 4:** `main.cc`: se tra gli argomenti c'è `--after-update=<pid>`, prima di creare l'applicazione aspetta che `/proc/<pid>` sparisca (controllo ogni 100 ms, al massimo 10 s). Poi togli l'argomento da quelli passati a Dart. Commento in italiano sul perché (spec §4).
- [ ] **Step 5:** Build release con il comando completo dei Global Constraints. Avvia `build/linux/x64/release/bundle/wonderflix` e controlla a mano:
  - l'app si apre con il tema scuro;
  - un video parte (libmpv del sistema);
  - un secondo avvio porta in primo piano la prima finestra.

  È normale che SMTC, Discord e notifiche diano avvisi nel log a questo punto.
- [ ] **Step 6:** Commit `build(app): runner Linux con istanza unica e libmpv di sistema`.

### Task 2: Piattaforma host, log, diagnostica e animazioni

Spec §6.4, §6.5, §6.6.

**Files:**
- Create: `app/lib/core/platform/host_platform.dart`
- Modify: `app/lib/core/platform/platform_info_io.dart`, `platform_info_web.dart`
- Modify: `app/lib/core/logging/app_log.dart` (`logsDirectory`)
- Modify: `app/lib/features/settings/diagnostics.dart` (riga del sistema, `openLogsFolderProvider`)
- Create: `app/lib/core/system/accessibility_animation_preference.dart` (estratta da `default_animation_preference_web.dart`, usata anche su Linux)
- Modify: `app/lib/core/system/default_animation_preference_io.dart`, `default_animation_preference_web.dart`
- Modify: `app/lib/features/settings/appearance_settings_section.dart`, `app/l10n/app_*.arb`
- Test: `app/test/core/platform/host_platform_test.dart`, `app/test/core/logging/…` (esistente per `logsDirectory`), `app/test/features/settings/diagnostics_test.dart` (esistente)

**Interfaces:**
- Produces:
  ```dart
  enum HostPlatform { windows, linux, androidTv, web }
  HostPlatform currentHostPlatform();             // io: da Platform; web: web
  final hostPlatformProvider = Provider<HostPlatform>((ref) => currentHostPlatform());
  Directory logsDirectory({Map<String, String>? env, HostPlatform? platform});
  String linuxSystemLine({required String osRelease, required Map<String, String> env, required String kernel});
  // es. "CachyOS · KDE · wayland · 7.3.8-1-cachyos"
  ```
- Chiavi l10n: `settingsAnimationsSystemLinux` («Come il sistema» / "Same as system"), `settingsAnimationsHintLinux` (testo che parla delle impostazioni del desktop).

- [ ] **Step 1: Test che falliscono.**
  - `logsDirectory(platform: linux, env: {'XDG_STATE_HOME': '/s'})` dà `/s/wonderflix/logs`. Senza `XDG_STATE_HOME` ma con `HOME=/h`, dà `/h/.local/state/wonderflix/logs`. Con un profilo di sviluppo, `logs-<profilo>`. Il caso Windows resta come oggi.
  - `linuxSystemLine` con un `os-release` d'esempio (`PRETTY_NAME="CachyOS"`, virgolette incluse) e con `PRETTY_NAME` mancante (fallback `NAME`, poi "Linux"). `XDG_SESSION_TYPE` assente → niente pezzo.
  - `buildDiagnostics`: l'etichetta della riga è "Linux" su Linux e "Windows" su Windows. Rinomina il parametro `windowsVersion` in `systemVersion` e aggiungi `systemLabel`.
- [ ] **Step 2:** Implementa. `openLogsFolderProvider`: `xdg-open` su Linux, `explorer.exe` su Windows (da `hostPlatformProvider`). La preferenza delle animazioni su Linux è `AccessibilityAnimationPreference` (legge `PlatformDispatcher.instance.accessibilityFeatures.disableAnimations`), su Windows resta `WindowsAnimationPreference`. Nella sezione aspetto, scegli i testi Linux se `hostPlatformProvider` è `linux`.
- [ ] **Step 3:** Prova a mano: Impostazioni › Diagnostica mostra "Linux: CachyOS · KDE · wayland · …"; "Apri cartella dei log" apre Dolphin su `~/.local/state/wonderflix/logs`; con "Velocità delle animazioni" di Plasma su "Istantanea", «Come il sistema» riduce le animazioni. Se il portale non lo passa, applica il ripiego di spec §11 (`AnimationDurationFactor` da `~/.config/kdeglobals`, con test) e scrivilo nel commit.
- [ ] **Step 4:** Commit `feat(app): log, diagnostica e animazioni su Linux`.

### Task 3: Discord su socket Unix

Spec §6.3.

**Files:**
- Create: `app/lib/core/discord/unix_discord_pipe.dart`
- Modify: `app/lib/core/discord/default_discord_pipe_io.dart`
- Modify: `app/lib/core/discord/discord_ipc.dart` (solo il commento di `open()`, che oggi cita solo Windows)
- Test: `app/test/core/discord/unix_discord_paths_test.dart`

**Interfaces:**
- Produces:
  ```dart
  List<String> discordSocketPaths(Map<String, String> env); // ordine di spec §6.3, 0..9 per cartella
  class UnixDiscordPipe implements DiscordPipe { UnixDiscordPipe({Map<String, String>? env}); }
  DiscordPipe createDiscordPipe(); // Windows → WindowsDiscordPipe, Linux → UnixDiscordPipe
  ```

- [ ] **Step 1: Test che falliscono** su `discordSocketPaths`. Casi:
  - con `XDG_RUNTIME_DIR=/run/user/1000`: 30 percorsi, i primi `/run/user/1000/discord-ipc-0..9`, poi `…/app/com.discordapp.Discord/discord-ipc-*`, poi `…/snap.discord/discord-ipc-*`;
  - senza `XDG_RUNTIME_DIR` ma con `TMPDIR`;
  - con nessuna variabile: si usa `/tmp`;
  - una barra finale nella variabile non produce `//`.
- [ ] **Step 2:** `UnixDiscordPipe` con FFI su `libc.so.6`:
  - `socket(AF_UNIX=1, SOCK_STREAM=1, 0)`, poi `connect` con `sockaddr_un` (110 byte: `sun_family` u16 + `sun_path` 108);
  - il primo percorso che si connette vince;
  - `write`: `send` in un ciclo finché i byte sono finiti;
  - `read`: `recv(..., MSG_DONTWAIT=0x40)`. Con `EAGAIN` restituisce vuoto, con 0 byte (chiuso) o un altro errore lancia `DiscordPipeException`. `errno` si legge da `__errno_location()`;
  - `close` idempotente.

  `createDiscordPipe` sceglie per `Platform.isWindows` (il file è già solo io).
- [ ] **Step 3:** Prova a mano con Discord aperto (pacchetto `discord` di CachyOS, o il Flatpak se è quello installato): nel player Discord mostra "Sta guardando…". Chiudere e riaprire Discord riconnette, come su Windows.
- [ ] **Step 4:** Commit `feat(app): Discord su Linux tramite socket Unix`.

### Task 4: Pannello media MPRIS

Spec §6.1.

**Files:**
- Modify: `app/pubspec.yaml` (`dbus`)
- Create: `app/lib/core/media_session/mpris_media_session.dart`
- Create: `app/lib/core/media_session/mpris_mapping.dart` (logica pura: stato→`PlaybackStatus`, metadati→mappa D-Bus, metodo→`MediaButton`)
- Modify: `app/lib/app/platform_startup_io.dart` (scelta Windows/Linux; l'override di `systemMediaSessionProvider` usa MPRIS su Linux)
- Test: `app/test/core/media_session/mpris_mapping_test.dart`, `app/test/core/media_session/mpris_media_session_test.dart`

**Interfaces:**
- Produces:
  ```dart
  class MprisMediaSession implements MediaSession {
    static Future<MprisMediaSession?> start({DBusClient? client, required Future<void> Function() raise});
    // null se il bus di sessione non c'è o il nome è già preso
  }
  ```
- `initPlatform` restituisce oggi `smtcReady`. Rinominalo in `mediaSessionReady` (anche in `main.dart` e `platform_startup_web.dart`). Su Linux, `start` va fatto in `initPlatform` e la sessione si tiene in una variabile del file, come `_decoderCaps`.

- [ ] **Step 1: Test che falliscono** su `mpris_mapping`:
  - `PlayPause` con stato Playing → `MediaButton.pause`, con Paused/Stopped → `play`;
  - `Metadata`: `mpris:trackid` è un `DBusObjectPath` (es. `/it/wonderflix/track/<n>`, nuovo a ogni `setMetadata`), `mpris:length` un `DBusInt64` in microsecondi, `xesam:artist` un array di stringhe, `xesam:title` una stringa;
  - `mpris:artUrl` presente solo se c'è l'URL, sottotitolo vuoto → niente `xesam:artist`;
  - `Position` in microsecondi.
- [ ] **Step 2:** `MprisMediaSession` con `DBusClient.session()`:
  - nome `org.mpris.MediaPlayer2.wonderflix`, oggetto `/org/mpris/MediaPlayer2` con le due interfacce, `org.freedesktop.DBus.Properties` e `PropertiesChanged` a ogni cambio (spec §6.1);
  - `Raise` chiama `raise` (`windowManager.show()` + `focus()`);
  - `setParty` non fa niente;
  - `clear` mette Stopped e metadati vuoti;
  - `dispose` libera il nome e chiude il client.

  Test della sessione con un client finto, o con un `DBusServer` locale del pacchetto `dbus` se lo permette: i metodi chiamati da fuori arrivano su `buttons`, e i cambi emettono `PropertiesChanged`.
- [ ] **Step 3:** Prova a mano:
  - durante un video, il widget multimediale di Plasma mostra titolo, sottotitolo e immagine;
  - play/pausa dal widget e dai tasti della tastiera funzionano, e "successivo" è spento se non c'è un episodio dopo;
  - uscendo dal player il widget si svuota;
  - `playerctl -l` mostra `wonderflix`, se `playerctl` c'è.
- [ ] **Step 4:** Commit `feat(app): pannello media MPRIS su Linux`.

### Task 5: Notifiche, finestra e portachiavi

Spec §6.2, §6.7, §6.8.

**Files:**
- Rename: `app/lib/features/inbox/windows_toasts*.dart` → `desktop_toasts*.dart` (aggiorna import ed export; i log "notifica di Windows" diventano "notifica di sistema")
- Modify: `app/lib/app/platform_startup_io.dart` (`localNotifier.setup` per sistema)
- Modify: `app/lib/app/window_setup.dart` (su Wayland solo la dimensione)
- Modify: dove si legge il token da `flutter_secure_storage` (trovalo con `grep -rn FlutterSecureStorage app/lib`), solo se serve dopo lo Step 3
- Test: `app/test/app/window_setup_test.dart` (esistente o nuovo)

- [ ] **Step 1: Test che falliscono:** una funzione pura `boundsToRestore(saved, displays, {required bool wayland})` dà la dimensione senza posizione su Wayland, e il comportamento attuale altrimenti. La finestra resta centrata da `WindowOptions(center: true)`.
- [ ] **Step 2:** Implementa. `localNotifier.setup(appName: 'WonderFlix')` su Linux. Windows resta `it.wonderflix.WonderFlix` con `ShortcutPolicy.ignore`.
- [ ] **Step 3:** Portachiavi:
  - prova l'accesso con KWallet attivo: deve funzionare e restare dopo il riavvio;
  - poi simula l'assenza del Secret Service (es. `DBUS_SESSION_BUS_ADDRESS=unix:path=/nonexistent ./wonderflix`, senza toccare il sistema) e guarda cosa succede.

  Se l'app va in crash o resta bloccata, aggiungi il messaggio di spec §6.8 (testo nuovo negli `.arb`, test sul ramo d'errore). Se mostra già un errore comprensibile, scrivilo nel commit e non toccare niente.
- [ ] **Step 4:** Prova a mano: arriva una notifica della posta in arrivo (Inbox), e il clic apre l'app. Su Wayland, chiusa e riaperta, la finestra mantiene la dimensione.
- [ ] **Step 5:** Commit `feat(app): notifiche e finestra su Linux`.

### Task 6: Aggiornamenti dell'AppImage

Spec §7.

**Files:**
- Modify: `app/lib/features/update/release_info.dart` (`UpdateTarget`, nome dell'AppImage, `releasePageUrl` da `html_url`)
- Modify: `app/lib/features/update/update_controller.dart`
- Create: `app/lib/features/update/appimage_installer.dart` (copia, `chmod`, rinomina, riavvio; file system e processi iniettati)
- Modify: `app/lib/features/update/update_gate.dart`, `update_banner.dart`, `mandatory_update_screen.dart` (pulsante "Apri la pagina della release" nel caso manuale)
- Modify: `app/l10n/app_*.arb`
- Test: `app/test/features/update/release_info_test.dart`, `update_controller_test.dart` (esistenti), `appimage_installer_test.dart` (nuovo)

**Interfaces:**
- Produces:
  ```dart
  enum UpdateTarget { windows, linux, tv }
  ReleaseInfo? parseRelease(Map<String, dynamic> json, {required UpdateTarget target});
  // linux: 'WonderFlix-$version-x86_64.AppImage' (+ '.sha256')
  final updateTargetProvider = Provider<UpdateTarget>(...); // da hostPlatformProvider
  final appImagePathProvider = Provider<String?>(...);       // env['APPIMAGE'], vuoto → null
  class UpdateState { ...; final bool manual; }              // si aggiorna solo dalla pagina della release
  Future<void> replaceAppImage({required File downloaded, required String appImagePath,
      required int pid, required ProcessStarter start});   // poi exit(0) fuori, nel provider
  ```

- [ ] **Step 1: Test che falliscono:**
  - `parseRelease` con i tre bersagli. Una release con solo `.exe` e `.apk` dà `null` per `linux`. `releasePageUrl` viene da `html_url`.
  - `updateChecksEnabledProvider` è false su Linux senza `APPIMAGE`, anche in release.
  - Cartella di `$APPIMAGE` non scrivibile: lo stato ha `manual: true` e nessun download parte.
  - `_installerFile` riconosce `WonderFlix-X.Y.Z-x86_64.AppImage(.part)` per la pulizia in `/tmp/WonderFlix`. La pulizia non legge mai la cartella di `$APPIMAGE`: test con due cartelle temporanee e un "AppImage in uso" dal nome di una versione vecchia, che deve restare.
  - `replaceAppImage`:
    - successo: il file di destinazione ha il contenuto nuovo e permessi 755, il `.part` non c'è più e il processo è avviato con `--after-update=<pid>`;
    - rinomina che fallisce: il file in uso è intatto, il `.part` sparisce, l'errore risale.
- [ ] **Step 2:** Implementa:
  - `installUpdateProvider` su Linux usa `replaceAppImage` poi `exit(0)`. Su Windows e TV resta com'è;
  - nel caso `manual`, banner e schermata obbligatoria mostrano "Apri la pagina della release" (`url_launcher`) al posto di "Riavvia ora"/"Aggiorna";
  - controllo di scrivibilità: crea e cancella un file temporaneo nella cartella, all'inizio di ogni `check()`.
- [ ] **Step 3:** Commit `feat(app): aggiornamento automatico dell'AppImage`. La prova a mano tra due AppImage vere si fa nel Task 8, Step 3: qui non c'è ancora l'AppImage.

### Task 7: Integrazione col menu del desktop

Spec §8.3.

**Files:**
- Create: `app/lib/core/system/desktop_entry.dart`
- Modify: `app/lib/app/platform_startup_io.dart` (a ogni avvio da AppImage, senza bloccare l'avvio)
- Modify: `app/lib/features/settings/` (sezione della diagnostica: "Rimuovi dal menu", solo su Linux con `$APPIMAGE`)
- Modify: `app/l10n/app_*.arb`
- Test: `app/test/core/system/desktop_entry_test.dart`

**Interfaces:**
- Produces:
  ```dart
  String desktopEntryContent({required String appImagePath}); // Exec con virgolette ed escape (spec Desktop Entry: \", \`, \$, \\)
  Future<void> installDesktopEntry({required String appImagePath, required Map<String, String> env,
      required Future<List<int>> Function() iconBytes});    // XDG_DATA_HOME o ~/.local/share
  Future<void> removeDesktopEntry({required Map<String, String> env});
  ```

- [ ] **Step 1: Test che falliscono:**
  - contenuto del `.desktop` con un percorso con spazi e con `$`. Deve contenere `Name=WonderFlix`, `Icon=it.wonderflix.WonderFlix`, `StartupWMClass=it.wonderflix.WonderFlix`, `Categories=AudioVideo;Video;Player;`, `Terminal=false`;
  - `installDesktopEntry` in una cartella temporanea scrive i due file. Un secondo giro con lo stesso contenuto non riscrive niente (data di modifica invariata);
  - `removeDesktopEntry` li cancella, anche se ne manca uno.
- [ ] **Step 2:** Implementa. L'icona viene da `rootBundle.load('assets/brand/app_icon.png')`. Dopo la scrittura, se esiste `update-desktop-database` lancialo su `applications/`; se fallisce, solo un log.
- [ ] **Step 3:** Il pulsante "Rimuovi dal menu" sta nelle impostazioni, vicino alla diagnostica, con una riga che spiega che riaprire l'AppImage lo rimette (spec §8.3).
- [ ] **Step 4:** Commit `feat(app): WonderFlix nel menu del desktop`.

### Task 8: Script dell'AppImage

Spec §8.1, §8.2.

**Files:**
- Create: `app/linux/packaging/build_appimage.sh`
- Create: `app/linux/packaging/AppRun`
- Create: `app/linux/packaging/it.wonderflix.WonderFlix.desktop` (quello dentro l'AppImage)
- Modify: `.gitignore` (cartelle di lavoro dello script, es. `app/build/appimage/`)

- [ ] **Step 1:** Lo script, `build_appimage.sh X.Y.Z`, eseguito da `app/` dopo la build release:
  1. Scarica in `build/appimage/tools/` versioni fisse di `linuxdeploy-x86_64.AppImage` e `appimagetool-x86_64.AppImage` (quello di AppImage/appimagetool, che usa il runtime statico di type2-runtime). Controlla gli SHA-256 scritti nello script, fermandosi se non tornano. Avvia gli strumenti con `--appimage-extract-and-run`: così non serve FUSE.
  2. Prepara l'AppDir: il bundle in `usr/bin/`, il `.desktop`, l'icona come `it.wonderflix.WonderFlix.png`, e `AppRun` che fa `exec "$APPDIR/usr/bin/wonderflix" "$@"`.
  3. `linuxdeploy --appdir … --executable usr/bin/wonderflix --library <libmpv.so.2 del sistema>` più `--exclude-library` per GTK/GLib/GObject/GIO/Cairo/Pango/GDK-Pixbuf/ATK/HarfBuzz/fontconfig/freetype, libsecret, libnotify, libva*, libdrm*, libvulkan*. Le librerie dei plugin Flutter in `usr/bin/lib/` devono trovare le dipendenze copiate: controlla RPATH (`$ORIGIN/../../lib` o simile) e scrivi nello script come lo risolvi.
  4. `appimagetool` produce `dist/WonderFlix-X.Y.Z-x86_64.AppImage`, poi `.sha256` nel formato `"<hash>  <nome>"` (lo stesso dell'exe, letto da `parseSha256File`).
  5. Alla fine stampa la dimensione e l'elenco delle `.so` incluse.
- [ ] **Step 2:** Prova in locale:
  - lo script gira su CachyOS e l'AppImage parte con doppio clic da Dolphin;
  - video con VA-API: nel log di mpv c'è `vaapi`. Se non si vede, attiva il log di mpv per la prova e poi toglilo;
  - nessuna `.so` vietata nell'elenco.

  **Attenzione**: un AppImage costruito su CachyOS contiene librerie compilate per CPU recenti (repo `znver4`) e serve solo a provare su questo PC. Quella da distribuire la fa la CI su Ubuntu (Task 9).
- [ ] **Step 3:** Prova vera dell'aggiornamento (spec §7.2):
  - due AppImage locali, X.Y.Z e X.Y.Z+1;
  - la vecchia avviata con `--dart-define=wfForceUpdateCheck=true` deve trovare la nuova, sostituirsi e riaprirsi una sola volta (`--after-update`).

  Trovare la nuova richiede una release su GitHub. Chiedi all'utente se creare un repo di prova (es. `hashdev512/wonderflix-update-test`) con una release che contiene la X.Y.Z+1, e una build con `githubRepo` che punta lì. Non crearlo senza il suo sì.
- [ ] **Step 4:** Commit `build(app): script dell'AppImage per Linux`.

### Task 9: CI e pipeline di release

Spec §8.1.

**Files:**
- Modify: `.github/workflows/ci.yml` (job `linux`)
- Modify: `.github/workflows/release.yml` (job `linux`, `needs: release`; aggiungilo anche a `needs` del job `web` se il sito deve aspettarlo, altrimenti no: decidi e scrivi il perché nel commento)

- [ ] **Step 1:** `ci.yml`, job `linux` su `ubuntu-24.04`:
  - installa i pacchetti di spec §8.1 con apt, poi Flutter 3.47.5 come gli altri job;
  - poi `pub get`, `gen-l10n`, `flutter build linux --release` con una configurazione finta (come fa oggi la CI per Windows; guarda come lo fa) e `build_appimage.sh 0.0.0-ci`;
  - `upload-artifact` dell'AppImage, così l'utente la può provare in una macchina virtuale.
- [ ] **Step 2:** `release.yml`, job `linux`:
  - stessa preparazione e configurazione dai Secrets (in bash, come il job `android`);
  - versione dal tag come gli altri job;
  - `build_appimage.sh $VERSION`, poi `gh release upload $GITHUB_REF_NAME dist/*.AppImage dist/*.sha256 --clobber` sulla bozza, come il job `android`.
- [ ] **Step 3:** Controlla la sintassi con `actionlint` se c'è (`paru -S actionlint` solo se l'utente vuole), altrimenti rileggi con attenzione. La prova vera arriva col push del branch: chiedi all'utente prima di spingere (Global Constraints). La CI deve passare su Windows (test e build) e su Linux (AppImage).
- [ ] **Step 4:** Commit `ci: build e release dell'AppImage per Linux`.

### Task 10: Documenti, controllo finale e prova a mano

Spec §9, §10.

**Files:**
- Modify: `CLAUDE.md` (sezione Commands: run, build release e AppImage su Linux, pacchetti di sistema, Flutter in `~/development/flutter`, nota su `DOTNET_ROLL_FORWARD`/ASP.NET per i test del plugin se hai verificato che serve; Gotchas: AppImage locale solo per questo PC)
- Modify: `docs/RELEASING.md` (job Linux, checklist Linux di spec §9)
- Modify: `README.md` (scaricare e avviare l'AppImage)

- [ ] **Step 1:** Documenti come sopra, in italiano.
- [ ] **Step 2:** `flutter gen-l10n`, `flutter analyze`, `flutter test` interi da `app/`.
- [ ] **Step 3:** Build release e AppImage dal worktree. Poi, insieme all'utente, la checklist Linux di `docs/RELEASING.md`:
  - CachyOS: avvio dal menu, istanza unica, widget media, tasti multimediali, Discord, notifiche, aggiornamento tra due versioni, VA-API, animazioni, log;
  - poi l'AppImage della CI in una macchina virtuale Ubuntu 24.04, se l'utente ne ha una.
- [ ] **Step 4:** Commit `docs: app Linux in CLAUDE.md, RELEASING e README`. Niente merge in `main` né push finché l'utente non ha provato e dato l'ok.
