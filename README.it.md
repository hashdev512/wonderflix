[English](README.md) · **Italiano**

# WonderFlix

Scegli il tuo dispositivo:

- [PC Windows](#windows)
- [Telefono o tablet Android](#telefono-o-tablet-android)
- [TV (Fire TV, Google TV, Android TV)](#tv)
- [iPhone, iPad o Mac](#iphone-ipad-o-mac)
- [PC Linux](#linux)

> Serve un account WonderFlix (nome utente e password, oppure un link d'invito).

---

## Windows

1. Apri l'[ultima release](https://github.com/hashdev512/wonderflix/releases/latest) e scorri fino a **Assets**.
2. Scarica **`WonderFlix-Setup-...exe`**.
3. Apri **Download** e fai doppio clic sul file.
   Se Windows mostra *"PC protetto da Windows"*, clicca **Ulteriori informazioni** → **Esegui comunque**.
4. Segui la procedura guidata, poi apri **WonderFlix** ed entra.

<details>
<summary>Aggiornamenti e disinstallazione</summary>

- **Aggiornamenti:** WonderFlix si aggiorna da solo e mostra in basso la barra con **Riavvia ora** quando ce n'è uno pronto (mai durante un video).
- **Quick Connect:** autorizza l'accesso da un altro dispositivo in *Impostazioni → Account → Autorizza un dispositivo*.
- **Disinstallazione:** apri *Impostazioni di Windows → App → App installate → WonderFlix → Disinstalla*.

</details>

---

## Telefono o tablet Android

1. Tocca **[Scarica WonderFlix per Android](https://hashvps.aiko.usbx.me/wonderflix/android.apk)** dal telefono o tablet.
   Se Chrome dice *"Il file potrebbe essere dannoso"*, tocca **Scarica comunque**.
2. Tocca il file scaricato (dalle notifiche oppure da **File** → **Download**).
3. Se Android chiede il permesso, tocca **Impostazioni**, attiva **Consenti da questa sorgente** (*Installa app sconosciute*) e torna indietro.
4. Tocca **Installa**, poi **Apri**, ed entra.

<details>
<summary>Notifiche, aggiornamenti e problemi</summary>

- **Notifiche:** apri *Impostazioni → Notifiche* → **Attiva notifiche su questo dispositivo** (su Android 13+ tocca **Consenti**). Sui dispositivi senza Google Play Services l'app funziona normalmente e gli avvisi restano nella cassetta *Notifiche*.
- **Aggiornamenti:** WonderFlix scarica gli aggiornamenti da solo e mostra **Aggiorna ora** (anche in fondo a *Impostazioni*). La prima volta attiva *Installa app sconosciute* per **WonderFlix**, torna indietro, tocca di nuovo **Aggiorna ora**, conferma **Aggiorna** e poi tocca **Apri** (resti già collegato).
- **Aggiornamento fallito:** se Android dice *"App non installata"*, disinstalla WonderFlix (*Impostazioni di Android → App → WonderFlix → Disinstalla*) e reinstallalo dal punto 1.
- **Altre info:** [`docs/INSTALLAZIONE-ANDROID.md`](docs/INSTALLAZIONE-ANDROID.md) · download alternativo: `WonderFlix-Android-...apk` nell'[ultima release](https://github.com/hashdev512/wonderflix/releases/latest).

</details>

---

## TV

*Funziona su Amazon Fire TV, Google TV e Android TV. Non funziona su LG, Samsung, Apple TV o Roku.*

1. Installa l'app **Downloader** (icona arancione, di AFTVnews) dallo store della TV.
2. Permetti a **Downloader** di installare app:
   - **Fire TV:** *Impostazioni → Il mio Fire TV → Opzioni sviluppatore → Installa app sconosciute* → attiva **Downloader**. *(Non vedi Opzioni sviluppatore? Vai su Il mio Fire TV → Informazioni e premi **OK 7 volte** sul nome del dispositivo.)*
   - **Google TV / Android TV:** *Impostazioni → Sistema → Info* (o *Preferenze del dispositivo → Info*), premi **OK 7 volte** su *Build del sistema operativo Android TV*, poi *Impostazioni → App → Sicurezza e limitazioni → Origini sconosciute* → attiva **Downloader**. *(Alcune TV lo chiedono da sole al punto 3.)*
3. Apri **Downloader**, scrivi **`8025402`** e premi **Go**.
4. Scegli **Installa**, poi **Apri**.
5. **Entra senza usare la tastiera del telecomando:** WonderFlix mostra un codice sulla TV. Dal telefono o PC (già collegato), apri *Impostazioni → Account → Autorizza un dispositivo* e scrivi quel codice.

<details>
<summary>Aggiornamenti e problemi</summary>

- **Non trovi l'app?** Su Google TV guarda in *App* in fondo alla Home e tieni premuto **OK** per metterla tra i preferiti.
- **Aggiornamenti:** apri *Impostazioni* (in fondo) → **Aggiorna**. La prima volta attiva *Installa app sconosciute* (o *Origini sconosciute*) per **WonderFlix**, torna indietro, premi di nuovo **Aggiorna**, conferma **Aggiorna** e poi premi **Apri**.
- **Aggiornamento fallito:** disinstalla WonderFlix e riparti dal punto 3 (*Fire TV: Impostazioni → Applicazioni → Gestisci applicazioni installate → WonderFlix → Disinstalla* · *Google TV / Android TV: Impostazioni → App → WonderFlix → Disinstalla*).
- **Indirizzo diretto:** `hashvps.aiko.usbx.me/wonderflix/tv.apk` · guida completa: [`docs/INSTALLAZIONE-TV.md`](docs/INSTALLAZIONE-TV.md).

</details>

---

## iPhone, iPad o Mac

Non serve scaricarla dallo store — usa WonderFlix nel browser su **[hashvps.aiko.usbx.me/wonderflix](https://hashvps.aiko.usbx.me/wonderflix/)**.

**Su iPhone o iPad** *(crea l'icona come un'app e attiva le notifiche)*:

1. Apri **[hashvps.aiko.usbx.me/wonderflix](https://hashvps.aiko.usbx.me/wonderflix/)** in **Safari**.
2. Tocca **Condividi** (il quadrato con la freccia verso l'alto in basso).
3. Tocca **Aggiungi alla schermata Home** → **Aggiungi**.
4. Apri **WonderFlix** dalla schermata Home ed entra.

**Su Mac (o qualsiasi browser):** apri **[hashvps.aiko.usbx.me/wonderflix](https://hashvps.aiko.usbx.me/wonderflix/)** ed entra.

<details>
<summary>Notifiche su iPhone / iPad</summary>

Apri **WonderFlix** dall'**icona nella schermata Home** *(non da una scheda di Safari)*, poi vai in *Impostazioni → Notifiche* → **Attiva notifiche su questo dispositivo**.

</details>

---

## Linux

1. Apri l'[ultima release](https://github.com/hashdev512/wonderflix/releases/latest) e scorri fino a **Assets**.
2. Scarica **`WonderFlix-...-x86_64.AppImage`** e spostalo in una cartella tua (per esempio `~/Applications`).
3. Tasto destro sul file → **Proprietà → Permessi** → attiva **Eseguibile** *(oppure esegui `chmod +x WonderFlix-*.AppImage`)*.
4. Doppio clic per aprirlo. Al primo avvio WonderFlix si aggiunge da solo al menu delle applicazioni.

<details>
<summary>Sistemi supportati, aggiornamenti e disinstallazione</summary>

- **Sistemi supportati:** Ubuntu 24.04+, Linux Mint 22+, Debian 13, Fedora 40+, openSUSE Tumbleweed, Arch e derivate (CachyOS, EndeavourOS, Manjaro). Ubuntu 22.04 e più vecchie non sono supportate.
- **Aggiornamenti:** automatici se l'AppImage è in una cartella scrivibile (evita `/opt`).
- **Salvataggio accesso:** serve un portachiavi (KWallet o GNOME Keyring, di solito già presenti).
- **Errore di FUSE:** non serve `libfuse2`; se non parte per un errore di FUSE, avvialo con `APPIMAGE_EXTRACT_AND_RUN=1 ./WonderFlix-*.AppImage`.
- **Disinstallazione:** dentro WonderFlix apri *Impostazioni → Rimuovi dal menu*, poi cancella il file `.AppImage`.

</details>
