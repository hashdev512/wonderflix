[English](INSTALL-ANDROID.md) · **Italiano**

# WonderFlix su Android (telefoni e tablet)

WonderFlix per telefoni e tablet Android (`it.wonderflix.app`) non è sul Google Play Store: si scarica da un indirizzo fisso e poi si aggiorna da solo dentro l'app.

Per **Fire TV**, **Google TV** e **Android TV** segui la guida dedicata in `docs/INSTALLAZIONE-TV.md`.

## Dispositivi supportati

Telefoni e tablet con Android (architetture ARM `armeabi-v7a` e `arm64-v8a`).

Sui dispositivi senza **Google Play Services** (per esempio alcuni modelli Huawei o ROM prive dei servizi Google) WonderFlix funziona normalmente per navigazione e riproduzione, ma le notifiche push in background non sono disponibili (le novità restano comunque nella cassetta *Notifiche* dentro l'app).

## 1. Scarica l'APK

Apri sul telefono o sul tablet l'indirizzo:

`https://hashvps.aiko.usbx.me/wonderflix/android.apk`

In alternativa puoi scaricare `WonderFlix-Android-X.Y.Z.apk` dall'ultima release pubblicata su GitHub (accanto c'è anche il file `.sha256` per controllarne l'integrità).

## 2. Consenti "Installa app sconosciute" e installa

1. Tocca il file `.apk` scaricato dalla notifica di download oppure dall'app *File* del dispositivo.
2. La prima volta Android blocca l'installazione e propone di aprire le impostazioni: vai in *Impostazioni di Android → Installa app sconosciute* e attiva l'interruttore per il browser (o il file manager) che hai usato.
3. Torna indietro, conferma *Installa* e al termine premi *Apri* (o *Fatto*).

WonderFlix compare tra le app del telefono o del tablet.

## 3. Accedi

All'apertura entra con **nome utente e password**, oppure con **Quick Connect** se hai già un altro dispositivo collegato (*Impostazioni → Account → Autorizza un dispositivo*).

## 4. Attiva le notifiche

1. Apri *Impostazioni → Notifiche* e premi **Attiva notifiche su questo dispositivo**.
2. Su **Android 13 e successivi**, Android chiede il permesso per inviare notifiche: premi *Consenti*. Se lo rifiuti per sbaglio, puoi riattivarlo da *Impostazioni di Android → App → WonderFlix → Notifiche*.
3. Dallo stesso pannello scegli quali tipi di notifica ricevere.

Se il dispositivo non ha i servizi Google Play (o se il server non ha ancora configurato Firebase FCM), nello stesso spazio compare il messaggio *"Le notifiche push non sono disponibili su questo dispositivo (servizi Google Play assenti o server non configurato)."*: non è un errore dell'app e puoi continuare a usarla normalmente.

## Aggiornamenti

Quando esce una versione nuova, WonderFlix la scarica da solo e mostra il banner con il pulsante **Aggiorna ora** (disponibile anche in *Impostazioni*, in fondo sotto la versione).

- La prima volta Android chiede il permesso: si apre *Impostazioni di Android → Installa app sconosciute*, attiva **WonderFlix**, torna indietro e premi di nuovo *Aggiorna ora* (o *Aggiorna*).
- Conferma *Aggiorna* (o *Installa*) nella finestra di Android. Alla fine tocca *Apri* (WonderFlix non si riapre da solo). Non serve rifare l'accesso.
- Se una versione è obbligatoria, WonderFlix mostra una schermata bloccante con *Aggiorna ora*.

**Se l'aggiornamento non va** (per esempio Android dice che l'app non è installata, oppure è cambiata la chiave di firma): disinstalla WonderFlix da *Impostazioni di Android → App → WonderFlix → Disinstalla* e reinstallalo dal punto 1. Dovrai rientrare con il tuo account.
