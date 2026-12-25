# Pubblicare una versione di WonderFlix

L'app controlla gli aggiornamenti su `https://api.github.com/repos/davidesidoti/wonderflix/releases/latest`: vede solo le release **pubblicate**, mai le bozze né le pre-release.

## Una volta sola: i Secrets

Il repository deve essere **pubblico**: l'app legge le release senza token, e con un repository privato GitHub risponde 404 e l'app non si aggiorna mai.

Su GitHub: *Settings → Secrets and variables → Actions → New repository secret*.

| Secret | Valore | Obbligatorio |
|---|---|---|
| `WONDERFLIX_SERVER_URL` | indirizzo https del server Jellyfin | sì |
| `WONDERFLIX_DISCORD_APP_ID` | Application ID dell'app Discord | no (senza, niente Rich Presence) |
| `WONDERFLIX_SUPPORT_URL` | link di "Scrivi all'admin" nell'accesso e nel recupero della password (es. invito Discord) | no |
| `WONDERFLIX_ACCESS_REQUEST_URL` | link del pulsante "Chiedi l'accesso" su Discord (es. `https://discord.com/users/<id>`) | no |

`githubRepo` non serve: la pipeline usa il repository stesso.

**APK Android (TV e mobile):** `WONDERFLIX_ANDROID_KEYSTORE` (il `.jks` in base64) e `WONDERFLIX_ANDROID_KEYSTORE_PASSWORD` (obbligatori per entrambi i flavor `tv` e `mobile`: senza, il job `android` fallisce e non esce mai un APK firmato con la chiave di debug). Li crea una volta sola `bash app/android/create_release_key.sh` dalla checkout principale: genera `app/android/wonderflix-release.jks` e `app/android/key.properties` (entrambi gitignored), carica i due Secrets con `gh` e non stampa mai la password. Salva i due file nel gestore di password: con una chiave nuova Android rifiuta l'aggiornamento e ogni TV o telefono/tablet va disinstallato e reinstallato.

**Notifiche push Android mobile (Firebase FCM):** `WONDERFLIX_ANDROID_GOOGLE_SERVICES` (obbligatorio: è il contenuto in base64 di `app/android/app/src/mobile/google-services.json`, gitignored, scaricato dalla Firebase Console per l'app Android `it.wonderflix.app`). In `release.yml` il flavor `tv` (`it.wonderflix.tv`) si compila *prima* di scrivere quel file (la TV non usa Firebase); poi il job decodifica il Secret per compilare il flavor `mobile` e fallisce se manca, così non esce mai un APK mobile di rilascio senza FCM. A fine job (`if: always()`) il file viene rimosso insieme al keystore. Carica il Secret con:

```bash
base64 -w0 app/android/app/src/mobile/google-services.json | gh secret set WONDERFLIX_ANDROID_GOOGLE_SERVICES
```

(Su macOS usa `base64 -i app/android/app/src/mobile/google-services.json | tr -d '\n' | gh secret set WONDERFLIX_ANDROID_GOOGLE_SERVICES`.)

Firma del codice (per ora spenta in `release.yml`): `WONDERFLIX_SIGNING_CERT` (certificato `.pfx` in base64) e `WONDERFLIX_SIGNING_PASSWORD`, poi togli `if: ${{ false }}` dai due passaggi di firma.

Prima di accenderla: passare i Secrets via `env:` invece che nello script, usare il percorso completo di `signtool.exe` del Windows Kit, cancellare `cert.pfx` a fine job e firmare anche il disinstallatore (`SignTool=` in `app/installer/wonderflix.iss`).

## Procedura

1. Aggiorna `version:` in `app/pubspec.yaml` (es. `0.1.1`) e fai commit su `main`.
2. Esegui la **checklist dei test manuali** (sotto) su una build locale.
3. Crea il tag e fai push:
   ```bash
   git tag v0.1.1
   git push origin v0.1.1
   ```
   Il tag deve essere esattamente `v` + la versione di `app/pubspec.yaml`, altrimenti la pipeline si ferma.
4. Attendi la fine di **Release** in *Actions*: la pipeline crea una GitHub Release in **bozza** con `WonderFlix-Setup-0.1.1.exe` e il suo `.sha256`; poi il job `android` aggiunge `WonderFlix-TV-0.1.1.apk` (da `app-tv-release.apk`, `it.wonderflix.tv`, armeabi-v7a + arm64-v8a, firmato con la chiave di rilascio) e `WonderFlix-Android-0.1.1.apk` (da `app-mobile-release.apk`, `it.wonderflix.app`, armeabi-v7a + arm64-v8a, con FCM e stessa chiave) con i rispettivi `.sha256`, e il job `linux` aggiunge `WonderFlix-0.1.1-x86_64.AppImage` e il suo `.sha256` (costruita su Ubuntu 24.04 con `app/linux/packaging/build_appimage.sh`). Se la rilanci sullo stesso tag (*Re-run jobs*), la release esiste già: la pipeline sostituisce solo i file (`gh release upload --clobber`), note e stato restano. Se `android` fallisce, la bozza resta senza gli APK Android (TV e/o mobile): non pubblicarla finché il job non è verde (TV e telefoni non vedrebbero l'aggiornamento), e il sito non esce. Lo stesso per `linux`: non pubblicare la bozza senza l'AppImage (le app Linux salterebbero quella release); il sito invece esce lo stesso, perché non contiene l'AppImage.
5. Scrivi le note di rilascio nella bozza in **inglese e italiano** (markdown), usando i marcatori per lingua — blocco inglese in alto, separatore `---`, blocco italiano sotto, e in fondo `<!-- wonderflix:min-version=X.Y.Z -->` quando l'aggiornamento è obbligatorio (passo 6):

   ```markdown
   <!-- wonderflix:notes lang=en -->
   ## What's new
   - ...

   ## Fixes
   - ...

   <!-- /wonderflix:notes -->

   ---

   <!-- wonderflix:notes lang=it -->
   ## Novità
   - ...

   ## Correzioni
   - ...

   <!-- /wonderflix:notes -->

   <!-- wonderflix:min-version=0.1.1 -->
   ```

   La riga `min-version` va inclusa solo se l'aggiornamento è obbligatorio (vedi passo 6). Lascia sempre una **riga vuota prima di ogni `<!-- /wonderflix:notes -->`**: serve alle app più vecchie (`<= 0.48.2`) per scartare il commento HTML come blocco a sé, invece di stamparlo dentro l'ultima voce dell'elenco. Le app che supportano le note localizzate mostrano solo la lingua impostata nell'app (inglese o italiano); le app precedenti e GitHub Releases mostrano entrambi i blocchi separati da `---`.
6. **Solo se l'aggiornamento è obbligatorio** (compatibilità col server, bug gravi): aggiungi alle note la riga
   ```
   <!-- wonderflix:min-version=0.1.1 -->
   ```
   dove `0.1.1` è la versione minima ancora accettata (di solito quella che stai pubblicando). La riga non compare nelle note mostrate nell'app.
7. Pubblica la bozza. Da questo momento le app installate la trovano (all'avvio o entro 6 ore).
8. Per le prove interne pubblica come **pre-release**: le app la ignorano. Ma **qualsiasi tag** aggiorna anche il sito per tutti gli utenti (il job `web` non guarda se è una bozza o una pre-release): un tag di prova pubblica il sito.
9. **Ricorda:** il marcatore si legge **solo nell'ultima release pubblicata**. Se una release successiva deve mantenere il blocco, riporta la stessa riga `min-version` (o una più alta).

## Come si aggiorna l'app

- Controllo all'avvio e ogni 6 ore (solo nelle build release).
- Se c'è una versione più nuova: scarica l'installer in `%TEMP%\WonderFlix`, verifica lo SHA-256, mostra "Aggiornamento pronto" con le note. *Riavvia ora* installa in silenzio e riapre l'app.
- Obbligatorio: schermata bloccante con avanzamento e *Aggiorna ora*.
- Mai durante la riproduzione: la barra o la schermata compaiono alla fine del video.
- Errori (rete, hash non valido): solo nel log (`%LocalAppData%\WonderFlix\logs`), nuovo tentativo al controllo successivo.
- Linux (solo se l'app è partita da un AppImage): scarica in `~/.cache/wonderflix/updates` (o `$XDG_CACHE_HOME/wonderflix/updates`), verifica lo SHA-256, *Aggiorna* sostituisce il file AppImage al suo posto (stesso percorso, anche se il nome ha ancora la versione vecchia) e lo riapre. Se la cartella dell'AppImage non è scrivibile, o la sostituzione non riesce, *Aggiorna* apre la pagina della release. Log in `~/.local/state/wonderflix/logs`.

## Installazione

- Per utente, senza permessi di amministratore: `%LocalAppData%\Programs\WonderFlix`.
- Collegamenti su Start e Desktop; disinstallazione da *Impostazioni → App*.
- La disinstallazione toglie il programma. Log, preferenze e credenziali restano (log in `%LocalAppData%\WonderFlix`, profili e token in `%AppData%\it.wonderflix\WonderFlix\flutter_secure_storage.dat`, un file cifrato con DPAPI).
- Linux: l'AppImage non si installa; si mette in una cartella dell'utente (es. `~/Applications`) e si apre. A ogni avvio l'app scrive, se mancano o sono cambiati, `~/.local/share/applications/it.wonderflix.WonderFlix.desktop` e l'icona in `~/.local/share/icons/hicolor/256x256/apps/`; se un altro programma (l'installer di AppImage di CachyOS, AppImageLauncher, Gear Lever) ha già messo la stessa AppImage nel menu, la sua voce non la scrive e toglie quella vecchia. Per disinstallare: Impostazioni → "Rimuovi dal menu", poi si cancella il file. Profili e token stanno nel portachiavi (KWallet o GNOME Keyring), i log in `~/.local/state/wonderflix/logs`.

## Checklist dei test manuali

Prima di ogni release, su un utente di prova:

- [ ] MKV con sottotitoli ASS interni, PGS interni e SRT esterni: resa corretta e sincronizzata.
- [ ] Ripresa dal minutaggio; stato "visto" sincronizzato con jellyfin-web.
- [ ] Ripiego sulla transcodifica (forzato: `--dart-define=wfBreakDirectPlay=true`).
- [ ] Salta intro, prossimo episodio, trickplay.
- [ ] Login con password e con Quick Connect; sessione scaduta.
- [ ] Quick Connect (app 0.34.0): codice generato sulla TV confermato da Impostazioni → Account su Windows/web; codice sbagliato; Quick Connect spento.
- [ ] Profili: aggiornamento dalla 0.10 senza rifare l'accesso (la sessione diventa il primo profilo, con il suo nome nel menu).
- [ ] "Chi guarda?" al riavvio con più profili, nella lingua dell'ultimo usato; un profilo si apre con un clic o con Invio.
- [ ] Aggiungi profilo con password e con Quick Connect; "Annulla" torna a "Chi guarda?"; con 5 profili "Aggiungi profilo" non c'è più.
- [ ] Cambia profilo dal menu dell'avatar e dalle Impostazioni; lingua, sottotitoli e Discord restano quelli di ogni profilo.
- [ ] Cambio di profilo in un watch party: conferma, uscita dal gruppo, "Chi guarda?".
- [ ] Profilo scaduto: attenuato in "Chi guarda?", "Accedi di nuovo" con il nome già scritto.
- [ ] Gestisci profili → Rimuovi; "Esci" dall'ultimo profilo porta all'accesso.
- [ ] Server giù aprendo un profilo da "Chi guarda?": "Riprova" riapre quel profilo.
- [ ] Immagine del profilo da Impostazioni ("Cambia immagine") e da "Gestisci profili" ("Modifica", spento su un profilo scaduto): un avatar della galleria, un file dal PC con il ritaglio (rotella e cursore; una foto girata del telefono si vede dritta) e "Togli immagine". L'immagine cambia nel menu, in Impostazioni, in "Chi guarda?" e in jellyfin-web.
- [ ] Dal PC: un file oltre 20 MB dà "Immagine troppo grande", un file che non è un'immagine "Immagine non valida".
- [ ] Le immagini degli altri (con il plugin 1.5.0): amici e richieste, inviti, party (fila, menu, chat), richiesta d'amicizia, sessioni dell'admin; chi non ha un'immagine resta con l'iniziale.
- [ ] Con un plugin senza la funzione `avatars` (1.4.0): solo iniziali per gli altri, nessun errore.
- [ ] Impostazioni → Account (in cima): "Cambia password" con la password attuale sbagliata ("Password attuale sbagliata") e giusta (avviso; questo PC resta dentro, jellyfin-web deve rientrare).
- [ ] Contatti per il recupero (plugin 1.6.0): collega Discord (password sbagliata, nome sbagliato, codice sbagliato, codice giusto) ed email; "Rimanda il codice" dopo 60 s; "Scollega" con la password.
- [ ] "Password dimenticata?" nell'accesso con un account di prova non admin con un contatto: il codice arriva, la password nuova fa entrare, arriva l'avviso "password cambiata"; un nome inesistente ha la stessa risposta.
- [ ] Promemoria "Proteggi il tuo account" nella cassetta per un utente senza contatti; il clic apre Impostazioni.
- [ ] Amministrazione → Utenti (plugin 1.6.0): righe con "Admin"/"Disattivato" e le icone dei contatti; sulla propria riga niente "Imposta password"; "Imposta password" a un account di prova (le sue sessioni si chiudono), "Invia codice di recupero" (arriva, e con "Ho già un codice" fa cambiare la password), "Scollega contatti".
- [ ] Amministrazione → Utenti → fascia "Recupero password" (clic per il dettaglio): Discord ed email, utenti con un contatto, promemoria, "Invia prova a me" con l'esito per canale.
- [ ] Home (plugin 1.7.0): Serie in arrivo e Film in arrivo con i clic (scheda della serie o pagina Seerr); Perché hai visto X, Le mie richieste, Continua la saga.
- [ ] Impostazioni → Home: sposta (trascinando, con le frecce, con Alt+↑/↓) e nascondi righe, la Home cambia; "Ripristina la Home predefinita"; il link "Personalizza la Home" in fondo alla Home.
- [ ] Amministrazione → WonderFlix → "Home per tutti": spegni e riaccendi una riga, cambia l'ordine, "Salva"; "Ripristina" con la conferma. "Sonarr e Radarr": "Prova collegamento".
- [ ] "Cosa guardo stasera?" (il dado sul carosello): filtri, "Un altro", "Riproduci" e "Dettagli"; i filtri restano riaprendo.
- [ ] "Match del film" (con due istanze): sala, inviti, voti (gesto, ✗/✓, ←/→), "È un match!", fine pila e "Altri 30 titoli", avvio del party e ingresso dell'altro membro.
- [ ] "Voti degli amici" (plugin 1.11.0, con due istanze): nel post-play del party il voto e "Salta"; la scoperta per tutti votato, per tempo scaduto (2 min) e con il pulsante; il conto di 15 s e la pillola "Voti del party" (apre il pannello a lato); l'uscita dal party durante la votazione; il voto dalla scheda di film e serie (per stagione) con la riga degli amici; la cancellazione di un commento da Amministrazione → WonderFlix → "Commenti degli utenti".
- [ ] Segnalazioni e sottotitoli (plugin 1.12.0, un admin e due utenti di prova, uno con la spunta sottotitoli): (1) un utente segnala un episodio, gli admin ricevono la notifica e l'utente con la spunta no; (2) l'admin apre la notifica, usa "Cerca sottotitoli", scarica un sottotitolo italiano e la traccia compare, poi "Sistemato" con nota e la notifica arriva all'utente; (3) l'utente con la spunta cerca e scarica dal player senza fermarlo e non vede le voci admin; (5) "Non sistemabile" con nota: arriva la notifica giusta. Da guardare anche: la transcodifica non si disturba quando si scarica un sottotitolo a metà video.
- [ ] Strumenti admin dei metadati (app 0.19.0, un admin e un utente non admin): (4) l'admin reidentifica un film (con un campo bloccato a mano: la casella "Sblocca i campi modificati a mano"), modifica un titolo e aggiorna i metadati, e verifica che il titolo bloccato resti; cambia locandina e sfondo (lo sfondo nuovo diventa il primo; un file oltre 10 MB viene rifiutato). Il non admin non vede le voci. Da guardare: la griglia delle immagini nella finestra vera, e che lo sfondo nuovo vada davvero in prima posizione (se il primo sfondo non è un file locale resta in fondo).
- [ ] Calendario delle uscite (app 0.20.0, plugin 1.13.0): sul server vero il mese di oggi e quello dopo, con le serie di Sonarr e i film di Radarr; un film già scaricato segnato in verde; clic su una serie della libreria e su un film da richiedere; frecce e Invio sulla griglia, "+n" e l'elenco del giorno. Pagina Richieste: un film approvato non ancora uscito in digitale ("In attesa dell'uscita" con le date) e una serie con il prossimo episodio. Con un plugin senza la funzione `calendar`: niente voce "Calendario" e nessun errore.
- [ ] Amministrazione → Download (app 0.23.0, plugin 1.14.0, un admin e un utente non admin): la scheda si vede solo all'admin e solo con il plugin 1.14.0 (con un plugin precedente non c'è). Una ricerca di un film mostra la scelta di WonderFlix evidenziata con il perché e gli scarti in grigio con il motivo. "Scarica" chiede conferma per una release con punteggio non migliore. "Cambia" toglie il download precedente da qBittorrent e scarica la nuova. "Va bene così" toglie il titolo da "Da ripassare". Layout stretto (finestra stretta o sito dal telefono): la scheda e la ricerca si leggono senza scorrere in orizzontale.
- [ ] Download, migliori episodi (app 0.24.0, plugin 1.15.0, un admin): la ricerca di una stagione senza un pack conveniente mostra in cima il riquadro "Migliori episodi", un singolo per episodio mancante (o "nessun file valido"), e con un pack scelto il riquadro non c'è. "Scarica tutti" parte una volta sola, mostra "Scarico 3/N", spegne i pulsanti, chiede conferma una volta se qualche episodio non verrebbe importato; alla fine lo SnackBar dice quanti sono partiti, e la pagina resta aperta se qualcuno è fallito. Layout stretto: il riquadro si legge senza scorrere in orizzontale.
- [ ] Amministrazione → Spazio (app 0.25.0, plugin 1.16.0, un admin): quota e divisione; Cancellare con i segnali e la scheda del titolo (Tienilo con la rotellina, Elimina con conferma e passi dal vivo); Alleggerisci con la barra del download fino alla sparizione della riga; Pulizia nei suoi gruppi; selezione in blocco con "Tieni selezionati" ed "Elimina selezionati" (panoramica e passi di tutti). Con un plugin senza la funzione `space` la scheda non c'è.
- [ ] Notifiche push (app 0.26.0, plugin 1.17.0): (1) iPhone con la web app dalla Home (sito di prova): attiva in Impostazioni → Notifiche, push con app chiusa e telefono bloccato, il tocco apre la schermata giusta, uscendo dall'account le push si fermano; (2) Chrome/Edge sul PC con la scheda chiusa: le stesse prove; (3) app Windows aperta e ridotta a icona: notifica e clic; la notifica deve comparire anche nell'app installata con l'installer e avviata dal collegamento del menu Start, e il pannello media (SMTC) mostra ancora WonderFlix; (4) preferenze: un tipo spento non arriva; (5) un evento admin per tipo, provocato a mano dove si può; (6) webhook di Seerr con i tre tipi nuovi spuntati.
- [ ] Download, "Serve te" (app 0.27.0, plugin 1.18.0, un admin): ogni riga "Serve te" ha la frase con i numeri e i suoi pulsanti (il consigliato pieno). "Scarica il migliore intanto" su "solo file con punteggio basso" e su "nessun file valido" con file troppo piccoli; "Va bene, aspetto" (riga in attesa "senza avvisi", la notifica sparisce); "Importa comunque" e "Scarta e cerca un altro" su un import bloccato, con il messaggio di Sonarr/Radarr. In download: barra con percentuale e tempo stimato; un torrent fermo sui metadati mostra da quanto e "Scarta e cerca un altro" (dopo 6 ore si sostituisce da solo). "Cerca ora": "Ricerca avviata", in coda e ricerca in corso con la barra animata, poi l'esito. Da ripassare: "Cerca un upgrade" solo sui titoli monitorati, il titolo passa in attesa e cerca. Con il plugin 1.17.0: i pulsanti di prima, nessun errore.
- [ ] Ricerca in background (app 0.28.0, plugin 1.19.0, un admin, dal sito di prova su iPhone e dall'app Windows): la ricerca di una stagione anime (minuti su Sonarr) mostra barra, "Ricerca su Sonarr in corso · m:ss" e la riga di aiuto, poi i risultati con i "Migliori episodi" pieni; chiudendo la pagina a metà e riaprendo la ricerca è ancora in corso o i risultati sono pronti; "Ricerca di nuovo" ne fa una nuova; senza rete "Connessione persa, riprovo…" e dopo tre errori "Riprova". Con il plugin 1.18.0: la ricerca di prima, nessun errore. Immagini su iPhone: le locandine di Download, Spazio, Calendario e delle righe "in arrivo" si vedono anche scorrendo una lista lunga; i loghi trasparenti restano in basso a sinistra.
- [ ] Ricerca su MIRCrew (app 0.29.0, plugin 1.20.0, un admin): una ricerca senza risultati validi (o con solo scarti) mostra "Cerca su MIRCrew", che apre la ricerca di MIRCrew nel browser col titolo (serie senza stagione ed episodio, film senza anno); il pulsante c'è anche sulle righe "Serve te" "Nessuna release trovata" e "Sotto il punteggio minimo". Un magnet aggiunto a mano in qUI con la categoria di Sonarr/Radarr compare in download e la voce si chiude all'import. Campo "External search link" vuoto nella pagina del plugin: nessun pulsante. Con il plugin 1.19.0: nessun pulsante, nessun errore.
- [ ] Download senza titolo (un admin, con un torrent nella categoria di Sonarr dal nome che Sonarr non abbina): dopo l'import fallito compare in "Senza titolo" sotto "Serve te", con nome, servizio, peso e messaggio; non conta in "Serve te" e non manda notifiche. "Rimuovi" chiede conferma: "Annulla" non tocca niente, confermando torrent e file spariscono da qBittorrent e la riga esce. Un import rifiutato di un titolo in libreria (`importPending` + warning) va in "Serve te" dopo circa 15 minuti, con "Scarta" consigliato. Con un plugin senza la funzione: nessuna sezione, nessun errore.
- [ ] Torrent già in qBittorrent (app 0.30.0, plugin 1.22.0, un admin): scegli dalla ricerca una release di un torrent già completo in qBittorrent. Al posto di "rifiutato" compare il dialogo con il nome del torrent; "Annulla" non cambia nulla; "Importa" dà "Import avviato" e i file del titolo scelto sostituiscono quelli in libreria, il torrent resta in seed con i suoi file e il giro non riscarica. Prova anche un film con un torrent di un solo file.
- [ ] Già al minimo (app 0.31.0, plugin 1.23.0, un admin): da Spazio → Alleggerisci, la riga uguale al file attuale dice "È il file che hai già", senza oro e senza Scarica; "Niente di più leggero con punteggio N o più" compare solo se non c'è niente di più leggero (di una stagione contano i pack interi). "Già al minimo" chiude la pagina: il titolo esce da Alleggerire e compare in Tenuti con l'etichetta; "Rimuovi" lo riporta. Un file di peso diverso al calcolo dopo lo fa tornare da solo. Con un plugin precedente il pulsante dà "Questo titolo non c'è più: ricalcola", nessun altro errore.
- [ ] Selezione degli orfani (app 0.32.0, un admin): da Spazio → Pulizia → File orfani, "Seleziona" mette le caselle (non sulle righe con altri collegamenti) e la pagina non torna in cima. "Seleziona tutti" prende anche le righe oltre "Mostra altri"; Maiusc con un tocco sceglie l'intervallo dall'ultima riga toccata, nei due sensi. "Elimina selezionati" mostra i percorsi e il totale; "Annulla" non tocca niente, confermando la finestra dei passi dice "N file" e i file spariscono dalla lista. Entrare in questa selezione esce da quella di "Cancellare", e viceversa.
- [ ] Ordine di "In attesa" (app 0.32.1, un admin): in Download, nella sezione "In attesa", vengono prima le voci in download, poi le ricerche in corso, poi quelle in coda, poi le altre; tra un aggiornamento e l'altro le righe si spostano solo se cambia il loro stato.
- [ ] Avanzamento della coda (app 0.36.0, un admin, su PC e Fire TV): Admin → Download con la coda piena: riquadro in cima con "cercati / totale", barra, fine stimata e ricerche all'ora; "In pausa" con i download automatici spenti; "Stima in calcolo…" appena partita; sparisce a coda vuota. Su TV il riquadro non prende il focus. Con un plugin precedente: nessun riquadro, nessun errore.
- [ ] Precedenza alle ricerche manuali (app 0.37.0, plugin 1.26.0, un admin, con la coda automatica piena): una ricerca manuale mostra "In attesa: sta finendo una ricerca automatica (…)" finché quella non finisce, poi "Ricerca su Sonarr in corso" da 0:00; nel frattempo nessuna nuova ricerca automatica parte e il riquadro della coda dice "In pausa: ricerca manuale in corso"; finita la ricerca manuale la coda riparte. Con il plugin 1.25.0: tutto come prima.
- [ ] Scarica subito (app 0.38.0, plugin 1.27.0, un admin, con la coda automatica piena e una ricerca in corso): nella scheda Download il campo restringe tutte le sezioni; una serie appena aggiunta mostra "Non è in lista", "Aggiorna ora" la fa comparire senza avviare altre ricerche; "Scarica subito" la porta davanti: nel log è la prima ricerca dopo quella in corso. Con il plugin 1.26.0: il filtro funziona, i due pulsanti non compaiono.
- [ ] Trailer (app 0.39.0, plugin 1.28.0): Colony da Windows, iPhone e Fire Stick parte dentro l'app; un titolo con trailer Jellyfin; un titolo senza; dopo un'ora il file non è più sul seedbox.
- [ ] Ricerca a mano di una stagione anime (app 0.40.0, plugin 1.29.0, Prowlarr configurato): i risultati arrivano da Prowlarr in pochi secondi, i motivi di scarto sono brevi; "Cerca con Sonarr" rifà la ricerca; Alleggerisci finisce.
- [ ] Togliere dalle righe della Home (app 0.35.0, su PC e Fire TV): la × nell'anteprima di una card di "Prossimi episodi" toglie la serie subito, "Annulla" la rimette; "Togli da Prossimi episodi" nel "⋯" della serie (anche dalla TV) la toglie e la voce diventa "Rimetti in Prossimi episodi". Guardato un episodio di una serie tolta, la serie torna; riaprendo l'app le serie tolte restano tolte, anche su un altro dispositivo. In "Continua a guardare" la × (o "Togli da Continua a guardare" nel "⋯" di film, episodio o serie) toglie il titolo, "Annulla" rimette il minuto di prima; tolto, il titolo non è più nemmeno in jellyfin-web e "visto" non cambia. La riga "Prossimi episodi" non si accorcia togliendo qualche serie.
- [ ] Sito web nel browser: login; un titolo HEVC in copia (TranscodeReasons solo audio); sottotitoli PGS, ASS e SRT; cambio traccia audio; Esc esce dal tutto schermo; chiudere la scheda ferma la sessione.
- [ ] Sito dal telefono (iPhone, sul sito di prova; vedi "Sito di prova"): barra in basso e "Altro" con tutte le voci; anteprima di una card tenendo premuto; un episodio con i controlli al tocco (tocco mostra/nasconde, doppio tocco ai lati salta di 10 s); salti e tracce; ricerca di un sottotitolo (e scaricamento); una richiesta; ogni scheda dell'Admin; Amici e Notifiche come pagina; un watch party con il sito sul PC; la tastiera sui campi (login, ricerca, chat: il campo resta visibile); rotazione verticale/orizzontale a metà video; tacca e barra home non coprono barre e controlli. Il gesto indietro del telefono su una finestra aperta come pagina (per esempio i sottotitoli) oggi chiude anche la pagina sotto: limite noto, non un errore nuovo.
- [ ] Aggiornamento da una versione precedente; aggiornamento obbligatorio.
- [ ] Note di rilascio bilingue: aprire "What's new" / "Novità" e la schermata di aggiornamento obbligatorio in inglese e in italiano mostra solo la lingua corrispondente, e cambiando la lingua dell'app le note visualizzate si aggiornano.
- [ ] TV col telecomando (app 0.34.0, Fire TV): avvio sulla Home col focus sul carosello; Sinistra apre la barra laterale e Su/Giù non la chiudono; Destra sull'ultimo pulsante e ⏪/⏩ cambiano diapositiva; tornando da un titolo o dal player il focus resta sulla card (anche se la riga è cambiata); pagina del titolo con la riga delle stagioni nella prima schermata; Cerca, Film/Serie, Stasera, La mia lista, Richieste; player di "2012" (OK, ±10 s, Audio e sottotitoli, Indietro) ed episodio successivo; Indietro nei pannelli del login e su "Chi guarda?"; doppio Indietro dalla Home esce.
- [ ] TV, installazione (Fire TV senza WonderFlix e, quando c'è, una TV Google TV / Android TV; istruzioni di `docs/INSTALLAZIONE-TV.md`): Downloader con il codice (o con l'indirizzo `hashvps.aiko.usbx.me/wonderflix/tv.apk`) scarica e installa l'ultima versione; ingresso con Quick Connect.
- [ ] TV, aggiornamento da Impostazioni (dalla build più bassa con la chiave di rilascio, vedi "Prima release con l'APK"): sotto la versione "WonderFlix X.Y.Z disponibile" e "Aggiorna" raggiungibile col telecomando, nessun banner. La prima volta si aprono le impostazioni "Installa app sconosciute" e Impostazioni spiega cosa fare; negato il permesso o tornati indietro, "Aggiorna" si ripreme e le impostazioni non si riaprono da sole. Concesso, "Aggiorna" apre l'installer di Android; "Annulla" lascia l'app usabile; confermando, l'installer finisce su "Fatto"/"Apri" (l'app non si riapre da sola) e con "Apri" WonderFlix è aggiornato e ancora dentro.
- [ ] TV, versione in Impostazioni (app 0.35.1, Fire TV): da "Quando mostrare i sottotitoli" Giù porta alla versione (bordo oro) e la pagina scorre fino in fondo, con l'aggiornamento sotto se c'è; con un aggiornamento pronto un altro Giù arriva su "Aggiorna".
- [ ] Server nuovo (app 0.35.2, PC, sito e Fire TV): l'app entra su `hashvps.aiko.usbx.me`: home, un episodio, Download, Spazio. Una 0.35.1 installata mostra subito l'aggiornamento obbligatorio, anche dalla schermata di login, sul PC e sulla TV. Il codice di Downloader porta al `tv.apk` del server nuovo; il sito risponde su `https://hashvps.aiko.usbx.me/wonderflix/`.
- [ ] TV, aggiornamento obbligatorio (`min-version` sopra la versione installata): schermata bloccante con "Aggiorna ora" a fuoco, la riga per reinstallare con Downloader; senza rete "Riprova" a fuoco. Un APK firmato con un'altra chiave (una build di debug sopra): Android rifiuta, l'app resta sulla schermata con il pulsante attivo.
- [ ] Discord Rich Presence attiva e disattivata.
- [ ] Admin → Utenti → ⋮ → "Associa Discord": cerca, anteprima, associa; poi il recupero di quell'utente arriva su quel Discord. "Associa email": lo stesso con l'indirizzo.
- [ ] Dashboard → "Other Discord server IDs" con il server degli amici (bot invitato lì): un utente che è solo in quel server collega Discord da Impostazioni, e "Associa Discord" lo trova.
- [ ] Pannello media di Windows con il nome "WonderFlix" (app installata).
- [ ] "Copia diagnostica" e cartella dei log.
- [ ] Amministrazione Cabina (app 0.41.0, un admin, su PC e su telefono web): colonna delle schede con i contatori (Sessioni, Manutenzione, Download, WonderFlix) e il server in cima con spia e Riavvia; nello stretto fila orizzontale che scorre con la scheda; sale con lo sfondo in Sessioni; tessere in Utenti con il recupero password; spie in Manutenzione, Download e WonderFlix (clic sulla spia apre il dettaglio); Registro per giorni; barra dello spazio; ricerca manuale con testa, righello dei pesi, scelta in evidenza, scartati per motivo, migliori episodi a tessere. Con il server spento il blocco del server dice l'errore e Riavvia resta raggiungibile.
- [ ] Tappabuchi 720p (app 0.42.0, plugin 1.31.0): un film/episodio che esiste solo in 720p compare in "Serve te" subito (senza aspettare i 7 giorni) con "Non c'è in 1080p: c'è un 720p da prendere intanto." e "Scarica il migliore intanto" lo scarica (diretto in qBittorrent, importato); una stagione con solo pack 720p non si divide e propone il pack; il giro non scarica mai un 720p da solo; dopo, un 1080p con punteggio almeno uguale lo sostituisce.
- [ ] Calendario nuovo (app 0.42.0): mese di oggi con passato spento, oggi in pillola oro con ✓ e ore, barrette oro/azzurre, cerchio oro su un'uscita passata non sul server, "+n altre", tooltip; elenco del giorno in ordine di ora, senza "TBA", con "n uscite · k già sul server"; "Prossimi 7 giorni" e ritorno al mese; sul web da iPhone si apre sui 7 giorni, nel Mese un tocco su un giorno ne mostra le uscite sotto la griglia.
- [ ] Richieste nuova (app 0.42.0, plugin 1.31.0, da admin su PC, poi finestra sotto 1024 px; web sul telefono e TV "Le mie" se possibile): le tre schede (In corso, Arrivate, Chiuse) con i conteggi nei titoli dei gruppi; un film in download (percentuale che sale), uno in attesa d'uscita, una serie in parte con il prossimo episodio; "Mostra altre" in Arrivate; Chiuse con una rifiutata (The Thundermans) e un titolo tolto già in Chiuse, per esempio "Fargo" (apre la scheda da richiedere; non serve toglierne uno); Approva e Rifiuta da "Da approvare" e la riga che compare in In corso di "Tutte"; TV: "Le mie" col telecomando.
- [ ] Film e Serie nuove (app 0.42.0, plugin 1.31.0): generi con conteggi, un genere apre il suo cartellone e Indietro ci torna; Ordina, verso, Decennio, Nascondi i visti, ricerca; serie In corso / Concluse; Saghe con ventaglio e visti; Stasera e Match filtrano per genere (anche serie con generi inglesi); TV: la griglia prende lo schermo quando il focus ci entra.
- [ ] La mia lista nuova (app 0.42.0): cartellone col prossimo titolo (VisionQuest "Riprendi S1 E8" apre il player al punto giusto), schede Tutti/Film/Serie e Indietro dalla scheda che torna alla stessa scheda; gruppi Da continuare / Da iniziare / Visti (chiuso, si apre); Ordina con "Aggiunti alla lista" (un titolo aggiunto adesso va in cima) e verso; cuore al passaggio del mouse con Annulla; "Togli i visti dalla lista" con Annulla (le serie in corso restano); lista vuota con Vai ai film / Vai alle serie; icona a cuore nella barra; TV: focus sul pulsante del cartellone, Togli i visti chiede conferma.
- [ ] Home nuova (app 0.42.0): carosello con la coda (si clicca, si riempie), trama e generi in italiano, niente titoli visti; Stasera in biglietti con i minuti che restano e Match/Cosa guardo stasera?; amici con le facce; In arrivo a giorni (apre il Calendario); frecce sul bordo solo se la riga scorre; link dei titoli; telefono con le tacche; TV con carosello basso, "Stasera?" e focus sul primo biglietto; alone che non scatta sulla Fire Stick.
- [ ] Stasera e Match nuovi (app 0.42.0): filtri come frase (con "serie" niente durata, generi in italiano), titolo con locandina e perché, Un altro con i già proposti (clic per riprenderli); sala Match con regole, posti, Invita accanto al nome; voto con carta verticale, pulsanti grandi e ← →, match come biglietti, "Avvia il party con N titoli", È un match nuovo; telefono; TV: focus su Un altro e parole della frase raggiungibili.
- [ ] TV, accesso col telecomando (app 0.42.0, Fire TV, "Aggiungi profilo"): scheda Password, Giù porta su Nome utente e Password con il bordo oro senza aprire la tastiera, poi su "Accedi"; OK su un campo apre la tastiera; "Avanti" (o Indietro) sul nome passa alla password, sulla password invia. Server irraggiungibile: la scheda Quick Connect c'è e mostra l'errore con "Riprova".
- [ ] Revisione finale, fase 1 (app 0.42.0): finestre e pannelli con titolo Bebas e piede comune, una sola chiusura nello stretto, campi in TV che non aprono la tastiera, player e Persona in TV col loro layout, generi tradotti.
- [ ] Revisione finale, fase 2 (app 0.42.0): player con i comandi a gruppi e i tasti nei tooltip, "−49:55 · finisce alle …", pallino sempre visibile, volume oro, Velocità (menu e pannello; nel party resta 1× e lo dice; il titolo dopo riparte da 1×), "Torna alla scheda"/"Torna alla Home", avvisi nella pastiglia; pausa con Riprendi, avanzamento e scheda Tasti, ? la apre e la chiude; Audio e sottotitoli con lingue in italiano e dettagli; telefono con le parole, Altro e foglio che si trascina; TV con cerchi grandi e nome del pulsante col focus, Velocità sulla Fire Stick; errore centrato col dettaglio, buffering con la linea oro, "Riproduci"; post-play e carta con "Riproduci tra N s" e "Guarda i titoli"; trailer con un solo Chiudi, pastiglia e tempi, "Torna indietro" partendo da catalogo/Cerca/La mia lista.
- [ ] Revisione finale, fase 3: scheda (app 0.42.0): film con "Film di …", titolo grande, una riga di dati con due generi in italiano, trama con Altro, azioni in ordine (↺ accanto al primario, Consiglia icona, ⋯ ultimo con Richiedi stagioni), "rimangono …" sotto il primario; serie con le stagioni "Stagione 1 · 8 episodi" che scorrono, ⋯ della stagione (Segna la stagione come vista: controllare in UserData che siano visti anche gli episodi), voti della stagione sotto le schede, Visto su un episodio, biglietto del prossimo episodio, anime lungo che scorre liscio; pannello voto con scala grande, parola e un piede; Persona senza titoli; saga vuota; pagina TMDB nello stretto; telefono con sei azioni con la parola; TV: nomi sotto le icone, Giù alle stagioni e al primo episodio.
- [ ] Revisione finale, fase 4 (app 0.42.0, da admin su PC, poi finestra sotto 1024 px; TV Segnala e Info): menu ⋯ con i gruppi La tua visione / Controlla e segnala / Admin, icone e puntini, in fondo allo schermo si apre sopra; Segnala con Su cosa? e Che problema c'è?, "Scegli che problema c'è" e "Aggiorna la segnalazione" su un doppione; elenco delle segnalazioni come la Cabina e "Segnalazione chiusa"; Modifica metadati con "Bloccato", data gg/mm/aaaa sbagliata che porta al campo, "N modifiche" e "Buttare le modifiche?" (mai durante il salvataggio); Identifica coi biglietti Ora e Dopo, "Attuale" e lo sblocco spento, una nuova ricerca toglie la scelta; Aggiorna metadati col pulsante che ripete la scelta e, su una serie, quante stagioni ed episodi tocca; Locandina che non cambia finché non premi "Usa questa locandina" (Annulla toglie la scelta); Sottotitoli che cercano da soli nella tua lingua, con Riprova, chiudibili durante la ricerca; Info tecniche a gruppi con Riprova e "Copiato" nel pulsante; TV: Segnala e Info tecniche come finestra (Su dalla fine porta alle versioni e a Riprova), menu con righe alte.
- [ ] Revisione finale, fase 5 (app 0.42.0; da admin su PC, poi finestra sotto 1024 px): Notifiche per giorno con avatar e locandina, ✕ sempre visibile, "Per te · Server" e "Svuota tutto? Sì, svuota" che toglie solo la vista scelta (senza voci che tornano a metà), un invito con "2 nel party" e "Unisciti" sul bordo destro; Amici con "N online", Da rispondere / Online / Offline / Richieste inviate, ⋯ "Invita a un Match" (la sala mostra "Invitato"), piede con Ho un codice e Apri un Match, ricerca con la rotellina; Consiglia con la griglia, "Scegli gli online" e "Invia a N amici", che scorre su schermi bassi; carte d'invito con Più tardi e la barretta che si ferma col mouse, due carte insieme con il pulsante oro sulla rimasta; toast "X ti invita a guardare Y"; TV: Consiglia col telecomando, carte d'invito col focus.
- [ ] Revisione finale, fase 6: Cerca nuova (app 0.42.0): campo con ✕, Esc che svuota e Invio che apre il miglior risultato (anche subito dopo aver scritto); ricerche recenti (solo su questo dispositivo, per profilo, ✕ e Cancella) e "Prova con un genere" con Film/Serie che apre il catalogo; "Aggiunti di recente"; per "ist" L'Istituto come miglior risultato col pezzo sottolineato, persone con ruolo e numero di titoli, Serie prima di Film, conteggi e "Vedi tutti" che apre il catalogo con la ricerca (Indietro torna; la scheda Film torna al catalogo intero), "Vedi tutte" le persone; un titolo trovato per il titolo originale in fondo con "Titolo originale: …"; linea oro mentre affini, coi risultati vecchi fermi e attenuati; "odissea" con Da richiedere sotto (Richiedi o lo stato, niente riquadri vuoti); telefono a due colonne; TV con una fila per sezione, il miglior risultato largo in testa, "Vedi tutti" in fondo, Su/Giù di fila in fila anche corte, Sinistra dalla prima carta alla barra, Indietro che chiude la tastiera senza aprire niente.
- [ ] Revisione finale, fase 7, prima dell'app (app 0.42.0): Chi guarda? con "N di 5 profili su questo PC" e la riga del limite a 5; Gestisci profili con Modifica e Rimuovi scritti (lo screen reader dice il nome); "Rimuovere X da questo PC?"; Immagine di X con Togli immagine e "Dal PC"; accesso "Accedi a WonderFlix", sessione scaduta con "Ciao", avviso grigio e "Non sei tu?", occhio della password e compilazione del gestore di password; Quick Connect col codice grande su una riga e i due passi; server irraggiungibile offline (rete staccata) con le lampade, il conto e "Riprova ora" che lo fa ripartire, "In attesa da N min" che resta quando il server passa a "si sta avviando"; splash fermo oltre 10 s con "Apro il profilo di X…" e "Cambia profilo"; banner dell'aggiornamento su due righe in una finestra stretta e "Download in corso…" invece di 0%; TV: focus sulle carte, Modifica/Rimuovi col telecomando con 5 profili, immagine senza "Dal PC" e col focus sulla galleria, "Chiedi all'admin di autorizzarti", focus su "Riprova ora" che resta anche dopo i tentativi, "Non sei tu?" che rimette il focus sul nome.
- [ ] Ritocchi finali (app 0.42.0): in Cerca "Esc svuota" accanto alla ✕ sul PC, "Vedi tutti" su Aggiunti di recente che apre il catalogo per data; TV: accesso con Quick Connect che sta nello schermo anche col testo di sistema grande.
- [ ] Video con un gioco in primo piano (app 0.42.1, PC con due monitor): un gioco selezionato sul primo monitor e un film sul secondo, in finestra e a schermo intero: niente fotogrammi neri né scatti; aprire, chiudere e riaprire il player; ridimensionare la finestra durante la riproduzione. Alla chiusura il log ha la riga `fine riproduzione` con i fotogrammi persi.
- [ ] Nome del dispositivo con caratteri non ASCII (app 0.42.2, Fire TV): con il Fire TV chiamato "2° FireTVStick di …" (il nome che Amazon dà al secondo dispositivo) Quick Connect mostra il codice e il login con password entra; in Dashboard → Dispositivi il nome compare con il "°". Una 0.42.1 con quel nome mostra l'aggiornamento obbligatorio dalla schermata di login.
- [ ] App Linux e film riguardati (app 0.43.0): la checklist "Linux" qui sotto sull'AppImage della release; un film già visto, riguardato a metà e chiuso, mostra "Riprendi da …" nella scheda, riparte da lì, ha la barra dell'avanzamento ed è tra "da continuare" in La mia lista (su Windows, Linux e TV).
- [ ] Inviti al match (app 0.44.0, plugin 1.32.0, tre account): chi entra su invito vede "Amici" e invita un terzo amico; tutti i membri vedono "Invitato" accanto a lui; l'avviso e la voce in cassetta hanno il nome di chi ha invitato; un amico offline compare dopo gli online, più spento, e trova l'invito nella cassetta. Con il plugin 1.31.0 chi entra su invito non vede la lista.
- [ ] Impostazioni nuova UI — PC: colonna delle sezioni (clic scorre, voce accesa segue lo scorrimento, `?section=`), righe con "dove si salva", notifiche a gruppi con interruttore di gruppo, anteprima sottotitoli, tessera account con Esci rosso; sito su telefono: fila delle sezioni, dimensione sottotitoli a menu; TV: elenco con spiegazione a destra, pannello delle scelte (OK cambia, Indietro chiude e il focus torna sulla riga), anteprima nel pannello della dimensione, niente decodifica hardware.

### Linux

Sul PC Linux (CachyOS, KDE, Wayland) con l'AppImage della build locale. Poi un AppImage costruito su Ubuntu in una macchina virtuale Ubuntu 24.04 pulita: lì basta che parta, compaia nel menu e (con una build configurata) entri e riproduca un video. L'artefatto `wonderflix-linux` di **CI** è senza configurazione e si ferma su "Configurazione mancante"; quello di **Release** è configurato.

- [ ] Doppio clic sull'AppImage da Dolphin (dopo `chmod +x`): l'app parte; al primo avvio compare "WonderFlix" nel menu delle applicazioni, con l'icona, e si avvia da lì. L'icona nella barra delle applicazioni è quella di WonderFlix.
- [ ] Istanza unica: riaprendo dal menu o dal file mentre l'app è aperta, si porta davanti la finestra già aperta, senza una seconda istanza.
- [ ] Widget media di Plasma durante un video: titolo, immagine, tempo; play/pausa, avanti/indietro dal widget; `playerctl -l` mostra WonderFlix e `playerctl play-pause` funziona. Chiudendo il player il widget si svuota.
- [ ] Tasti multimediali della tastiera (play/pausa, successivo) durante un video.
- [ ] Discord Rich Presence attiva e disattivata (Discord nativo; se c'è, anche Flatpak).
- [ ] Notifiche del desktop (invito a un party, una notifica del server): compaiono con il nome WonderFlix, il clic apre la schermata giusta.
- [ ] Portachiavi: con KWallet chiuso (o dopo un riavvio) l'accesso resta salvato; senza nessun portachiavi l'app avvisa "Serve un portachiavi" e non va in crash.
- [ ] Aggiornamento da una versione vecchia: un AppImage più vecchio trova la release, *Aggiorna* sostituisce il file, l'app si riapre una sola volta con la versione nuova; il collegamento nel menu funziona ancora. AppImage in una cartella non scrivibile: *Aggiorna* apre la pagina della release. Sostituzione che non riesce (per esempio `sudo chattr +i` sull'AppImage, da togliere dopo con `chattr -i`): la barra, o la schermata bloccante, passa ad "Apri la pagina della release" senza riprovare.
- [ ] Decodifica hardware: con un 4K HEVC o AV1 nel log di mpv c'è `vaapi` (Radeon/Intel con Mesa), e la CPU resta bassa.
- [ ] Animazioni: Impostazioni → "Come il sistema"; con "Velocità delle animazioni" di Plasma su "Istantanea" le animazioni si riducono, rimesse normali tornano.
- [ ] "Copia diagnostica" ha la riga "Linux: <distribuzione> · KDE · wayland · <kernel>"; "Apri cartella dei log" apre `~/.local/state/wonderflix/logs` nel file manager.
- [ ] Finestra: su Wayland si ricorda la dimensione; su X11 anche la posizione.
- [ ] Impostazioni → "Rimuovi dal menu": la voce sparisce dal menu delle applicazioni (e l'icona da `~/.local/share/icons`); riaprendo l'AppImage torna.

### Android mobile

Su un telefono/tablet Android vero (con Google Play Services) e, per la parte UI senza push, eventualmente su un emulatore `x86_64` in build `debug`. L'APK di rilascio (`it.wonderflix.app`) si installa da `https://hashvps.aiko.usbx.me/wonderflix/android.apk` o dall'artefatto `wonderflix-android` di **Release** (guida utente: `docs/INSTALLAZIONE-ANDROID.md`).

- [ ] Splash scuro all'avvio (nessun flash bianco) su telefono (verticale e orizzontale) e tablet; layout senza overflow né sovrapposizioni con tacca o barra di navigazione di sistema.
- [ ] Login con password e con Quick Connect; riavviando l'app la sessione resta attiva.
- [ ] Barra di navigazione in basso e scheda *Altro* con tutte le voci funzionanti.
- [ ] Impostazioni: **assenti** Discord Rich Presence, decodifica hardware e "Apri cartella dei log"; presenti "Come il sistema" (spiegazione legata a "Rimuovi animazioni" di Android), icona smartphone per le impostazioni locali del dispositivo e il riquadro *Attiva notifiche su questo dispositivo*.
- [ ] Selettore file di sistema per caricare sottotitoli esterni (`.ass` e `.srt`) e cambio immagine profilo (avatar dalla galleria e foto dal dispositivo con ritaglio).
- [ ] Player immersivo in orizzontale (barre di sistema nascoste), controlli al tocco, doppio tocco ai lati (±10 s), **MediaSession** (controlli multimediali di sistema/schermata di blocco con titolo, play/pausa, avanti/indietro e chiusura pulita a fine riproduzione) e **singolo** gesto/tasto Indietro per uscire dal player (o chiudere il foglio/pannello aperto senza chiudere la pagina sotto).
- [ ] Notifiche push FCM (build release con `google-services.json` e plugin configurato con `FcmServiceAccountJson`): permesso Android 13+ al primo *Attiva notifiche su questo dispositivo*, ricezione in **foreground** e in **background**/app chiusa, tocco sulla notifica che apre la schermata corretta, cambio lingua che ri-registra il token e logout che ferma le push. Su un dispositivo senza Google Play Services compare il messaggio di non disponibilità senza errori.
- [ ] Aggiornamento in-app: banner **Aggiorna ora** visibile sopra la barra in basso (non coperto), richiesta del permesso *Installa app sconosciute* la prima volta, conferma *Installa*/*Apri* con sessione mantenuta; schermata bloccante per `min-version`.

## Sito web

Lo stesso tag `vX.Y.Z` fa partire anche il job `web` di **Release**, dopo quelli di Windows e Android (`needs: [release, android]`: se uno dei due fallisce il sito non esce; il tag lo controllano già quei job; il job `linux` non lo aspetta, perché il sito non contiene l'AppImage): compila il sito (`flutter build web --wasm`, base `/wonderflix/`) con la stessa configurazione dei Secrets e lo copia con `rsync` in `~/wonderflix-web` sul server. Prima i file, poi `index.html`; i file che non esistono più vengono tolti. Il sito è su `https://hashvps.aiko.usbx.me/wonderflix/` e non ha bozza: va online appena il job finisce, anche se la release di Windows resta in bozza.

Il job `web` copia anche gli APK Android dal job `android` prima del primo `rsync`:

- artefatto `wonderflix-tv` → `build/web/tv.apk` (`https://hashvps.aiko.usbx.me/wonderflix/tv.apk`, usato dal codice di Downloader per le TV);
- artefatto `wonderflix-android` → `build/web/android.apk` (`https://hashvps.aiko.usbx.me/wonderflix/android.apk`, download diretto per telefoni e tablet Android).

Entrambi diventano pubblici al tag, appena il job `web` finisce, anche se la release di GitHub è ancora in bozza: chi scarica da quegli indirizzi fissi prende già quella versione (le app già installate no, finché la release non è pubblicata).

**Secrets del sito** (oltre a quelli sopra):

| Secret | Valore |
|---|---|
| `WONDERFLIX_DEPLOY_SSH_KEY` | chiave privata SSH (senza passphrase) usata solo per il deploy |
| `WONDERFLIX_DEPLOY_KNOWN_HOSTS` | riga di `known_hosts` del server (`ssh-keyscan -t ed25519 149.40.59.140`) |

La chiave pubblica sta in `~/.ssh/authorized_keys` dell'utente `hashvps` sul server, vincolata a `command="/usr/bin/rrsync /home/hashvps/wonderflix-web"` (con `restrict`): può solo copiare file in quella cartella. Per rigenerarla: `ssh-keygen -t ed25519 -N "" -f deploy_key`, nella riga di `authorized_keys` sostituisci solo la parte `ssh-ed25519 AAAA…` con il contenuto di `deploy_key.pub`, lasciando il prefisso `restrict,command="/usr/bin/rrsync /home/hashvps/wonderflix-web"`, aggiorna il Secret con la privata (`gh secret set WONDERFLIX_DEPLOY_SSH_KEY < deploy_key`) e cancella i due file locali.

**Rimettere una versione vecchia:** in *Actions* apri il run di **Release** del tag precedente e premi *Re-run* sul solo job `web`. Ricompila e ricopia quella versione (con `tv.apk` e `android.apk` dagli artefatti di quel run, finché GitHub li conserva: 90 giorni). Su un tag fino a `v0.33.0` il workflow è quello vecchio, senza `tv.apk` né `android.apk` (e sui tag precedenti al flavor `mobile` manca `android.apk`): l'`rsync --delete` toglie dal sito gli APK assenti finché non si rilancia `web` su un tag recente.

**nginx:** la conf del sito (file statici, `.wasm` e `.mjs` con il tipo giusto, `location ~ ^/wonderflix/(tv|android)\.apk$` come `application/vnd.android.package-archive` senza cache e con header COOP/COEP) è in `app/deploy/wonderflix.conf`; va in `~/.apps/nginx/proxy.d/` sul server, poi `app-nginx restart`. La CI copia solo i file del sito, non la conf (e non mette `wonderflix.conf` in `build/web/`): quando `wonderflix.conf` cambia (come per l'aggiunta di `android.apk`), copiala a mano al rilascio (fine riga LF), controlla con `/usr/sbin/nginx -t -p $HOME/.apps/nginx/ -c nginx.conf` e ricarica.

**Prima release con l'APK (prova):** prima di taggarla, sul Fire Stick deve esserci una build con la chiave di rilascio e una versione più bassa: da `app/`, con `key.properties` e `wonderflix-release.jks` in `app/android/`, metti a mano `version: 0.33.99` in `pubspec.yaml` (non committarlo), `flutter build apk --flavor tv --release --dart-define-from-file=config/wonderflix.json`, installa `build/app/outputs/flutter-apk/app-tv-release.apk` con adb e rimetti `pubspec.yaml` (per il mobile usa `--flavor mobile`, che genera `build/app/outputs/flutter-apk/app-mobile-release.apk`). La release da provare deve essere almeno la `0.34.0` (il versionCode della 0.33.99 è 33099: una 0.33.x più alta non basta). Dopo la pubblicazione della release, la TV deve vederla e aggiornarsi da Impostazioni (la prima volta chiede il permesso di installare app).

## Sito di prova

Ogni tag pubblica il sito per tutti, quindi la build di un ramo si prova su un percorso separato dello stesso server: `https://hashvps.aiko.usbx.me/wonderflix-prova/` (file in `~/wonderflix-web-prova/`). È la stessa origine del sito vero, quindi il login di Jellyfin funziona. Per lo stesso motivo condivide con il sito pubblicato anche il `localStorage` (login e impostazioni): entrare o cambiare un'impostazione qui vale anche là.

1. Build (da `app/`), con la base del percorso di prova:
   ```bash
   flutter build web --wasm --base-href /wonderflix-prova/ --pwa-strategy=none --dart-define-from-file=config/wonderflix.json
   ```
2. Copia (prima tutto tranne `index.html`, poi `index.html`; i file che non esistono più vengono tolti):
   ```bash
   rsync -a --delete --exclude index.html build/web/ ultra:~/wonderflix-web-prova/
   rsync -a build/web/index.html ultra:~/wonderflix-web-prova/
   ```
   Da Git Bash su Windows: la build va lanciata con `MSYS_NO_PATHCONV=1`, altrimenti `/wonderflix-prova/` diventa un percorso di Windows. E lì `rsync` non c'è: si copia con `tar` in una cartella nuova che poi prende il posto della vecchia:
   ```bash
   tar czf - -C build/web . | ssh ultra 'rm -rf ~/wonderflix-web-prova.new && mkdir ~/wonderflix-web-prova.new && tar xzf - -C ~/wonderflix-web-prova.new && rm -rf ~/wonderflix-web-prova && mv ~/wonderflix-web-prova.new ~/wonderflix-web-prova'
   ```
3. **Solo la prima volta:** copia `app/deploy/wonderflix-prova.conf` in `~/.apps/nginx/proxy.d/wonderflix-prova.conf` sul server e `app-nginx restart`. Le copie successive non toccano nginx.

La conf ha gli stessi header del sito vero (COOP/COEP, `no-cache`, `.wasm`, `.mjs`, niente log). Il sito di prova non è collegato ai tag: va aggiornato a mano.

## Plugin "WonderFlix Watch Party"

Il plugin del server (cartella `plugin/`, spec E) ha versioni e release sue, separate dall'app.

1. Aggiorna `<Version>` in `plugin/Jellyfin.Plugin.WonderFlixWatchParty/Jellyfin.Plugin.WonderFlixWatchParty.csproj` (es. `1.0.1`) e fai commit su `main`. Il workflow compila con la versione del tag: tienila uguale a quella del csproj.
   I test del plugin girano con le dll della versione di Jellyfin del server
   (oggi 10.11.9, nel progetto di test), il plugin si compila contro la
   10.11.0: Jellyfin cambia API anche nelle patch. Quando il server si
   aggiorna, alza `Jellyfin.Controller`/`Jellyfin.Model` nel progetto di test
   e rilancia i test. Amicizie e richieste stanno in
   `plugins/configurations/WonderFlixWatchParty/friends.json`.
   La cassetta delle notifiche sta in
   `plugins/configurations/WonderFlixWatchParty/inbox.json` e l'impostazione
   dei nuovi titoli in
   `plugins/configurations/Jellyfin.Plugin.WonderFlixWatchParty.xml`. I
   contatti per il recupero della password stanno in
   `plugins/configurations/WonderFlixWatchParty/contacts.json`, le sue
   impostazioni (bot Discord, SMTP, promemoria) nello stesso XML: un
   aggiornamento del plugin non le tocca.
2. Prova a mano sul server (README del plugin: `pack.sh` e copia via SFTP nei `plugins/` di Jellyfin). Finita la prova, la cartella copiata va tolta prima del passo 6.
3. Crea il tag e fai push:
   ```bash
   git tag watch-party-plugin-v1.0.1
   git push origin watch-party-plugin-v1.0.1
   ```
4. Il workflow **Watch party plugin** pubblica una **pre-release** con `wonderflix-watch-party_1.0.1.zip` e `.zip.md5`. È sempre pre-release e mai "latest": l'app legge `releases/latest` per i propri aggiornamenti.
5. Aggiungi la versione in cima a `versions` in `plugin/manifest.json` e fai push su `main`:
   ```json
   {
     "version": "1.0.1.0",
     "changelog": "…",
     "targetAbi": "10.11.0.0",
     "sourceUrl": "https://github.com/davidesidoti/wonderflix/releases/download/watch-party-plugin-v1.0.1/wonderflix-watch-party_1.0.1.zip",
     "checksum": "<contenuto del file .md5>",
     "timestamp": "2026-10-02T12:00:00Z"
   }
   ```
6. Sul server: prima togli da `plugins/` un'eventuale cartella copiata a mano (passo 2), poi Dashboard → Plugin → Catalogo → aggiorna (o installa) **WonderFlix Watch Party** e riavvia Jellyfin (su Ultra.cc: `app-jellyfin restart`).

Il repository dei plugin si aggiunge una volta sola: Dashboard → Plugin → Repository → **+**, URL `https://raw.githubusercontent.com/davidesidoti/wonderflix/main/plugin/manifest.json`.

**Jellyfin 12:** serve una build nuova (net10.0, `targetAbi` `12.0.0.0`) prima di aggiornare il server.
