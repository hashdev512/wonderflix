**English** · [Italiano](README.it.md)

# WonderFlix

Choose your device:

- [Windows PC](#windows)
- [Android phone or tablet](#android-phone-or-tablet)
- [TV (Fire TV, Google TV, Android TV)](#tv)
- [iPhone, iPad, or Mac](#iphone-ipad-or-mac)
- [Linux PC](#linux)

> You'll need a WonderFlix account (username and password, or an invite link).

---

## Windows

1. Open [Latest Release](https://github.com/hashdev512/wonderflix/releases/latest) and scroll down to **Assets**.
2. Download **`WonderFlix-Setup-...exe`**.
3. Open **Downloads** and double-click the file.
   If Windows shows *"Windows protected your PC"*, click **More info** → **Run anyway**.
4. Follow the installer, then open **WonderFlix** and sign in.

<details>
<summary>Updates & uninstall</summary>

- **Updates:** WonderFlix updates itself automatically and shows a **Restart now** bar at the bottom when ready (never during a video).
- **Quick Connect:** sign in from another device via *Settings → Account → Authorize a device*.
- **Uninstall:** open *Windows Settings → Apps → Installed apps → WonderFlix → Uninstall*.

</details>

---

## Android phone or tablet

1. Tap **[Download WonderFlix for Android](https://hashvps.aiko.usbx.me/wonderflix/android.apk)** on your phone or tablet.
   If Chrome says *"File might be harmful"*, tap **Download anyway**.
2. Tap the downloaded file (from your notifications or **Files** → **Downloads**).
3. If Android asks for permission, tap **Settings**, turn on **Allow from this source** (*Install unknown apps*), and go back.
4. Tap **Install**, then **Open**, and sign in.

<details>
<summary>Notifications, updates & troubleshooting</summary>

- **Notifications:** open *Settings → Notifications* → **Turn on notifications on this device** (tap **Allow** on Android 13+). Devices without Google Play Services still work normally; updates appear in the in-app *Notifications* inbox.
- **Updates:** WonderFlix downloads updates automatically and shows **Update now** (also at the bottom of *Settings*). The first time, turn on *Install unknown apps* for **WonderFlix**, go back, tap **Update now** again, confirm **Update**, then tap **Open** (you stay signed in).
- **Update fails:** if Android says *"App not installed"*, uninstall WonderFlix (*Android Settings → Apps → WonderFlix → Uninstall*) and reinstall from step 1.
- **More details:** [`docs/INSTALL-ANDROID.md`](docs/INSTALL-ANDROID.md) · alternative download: `WonderFlix-Android-...apk` on [Latest Release](https://github.com/hashdev512/wonderflix/releases/latest).

</details>

---

## TV

*Works on Amazon Fire TV, Google TV, and Android TV. Does not work on LG, Samsung, Apple TV, or Roku.*

1. Install the **Downloader** app (orange icon, by AFTVnews) from your TV's app store.
2. Allow **Downloader** to install apps:
   - **Fire TV:** *Settings → My Fire TV → Developer options → Install unknown apps* → turn on **Downloader**. *(No Developer options? Go to My Fire TV → About and press **OK 7 times** on your device name.)*
   - **Google TV / Android TV:** *Settings → System → About* (or *Device Preferences → About*), press **OK 7 times** on *Android TV OS build*, then *Settings → Apps → Security & restrictions → Unknown sources* → turn on **Downloader**. *(Some TVs ask automatically in step 3.)*
3. Open **Downloader**, type **`8025402`**, and press **Go**.
4. Select **Install**, then **Open**.
5. **Sign in without the remote keyboard:** WonderFlix shows a code on your TV. On your phone or PC (already signed in), open *Settings → Account → Authorize a device* and enter that code.

<details>
<summary>Updates & troubleshooting</summary>

- **Can't find the app?** On Google TV, look under *Apps* at the bottom of Home and hold **OK** to move it to your favorites.
- **Updates:** open *Settings* (bottom) → **Update**. The first time, turn on *Install unknown apps* (or *Unknown sources*) for **WonderFlix**, go back, press **Update** again, confirm **Update**, then press **Open**.
- **Update fails:** uninstall WonderFlix and repeat from step 3 (*Fire TV: Settings → Applications → Manage Installed Applications → WonderFlix → Uninstall* · *Google TV / Android TV: Settings → Apps → WonderFlix → Uninstall*).
- **Direct URL:** `hashvps.aiko.usbx.me/wonderflix/tv.apk` · full guide: [`docs/INSTALL-TV.md`](docs/INSTALL-TV.md).

</details>

---

## iPhone, iPad, or Mac

No app store download needed — use WonderFlix in your browser at **[hashvps.aiko.usbx.me/wonderflix](https://hashvps.aiko.usbx.me/wonderflix/)**.

**On iPhone or iPad** *(adds an app icon and enables notifications)*:

1. Open **[hashvps.aiko.usbx.me/wonderflix](https://hashvps.aiko.usbx.me/wonderflix/)** in **Safari**.
2. Tap **Share** (the square with an arrow pointing up at the bottom).
3. Tap **Add to Home Screen** → **Add**.
4. Open **WonderFlix** from your Home Screen and sign in.

**On Mac (or any browser):** just open **[hashvps.aiko.usbx.me/wonderflix](https://hashvps.aiko.usbx.me/wonderflix/)** and sign in.

<details>
<summary>Notifications on iPhone / iPad</summary>

Open **WonderFlix** from your **Home Screen icon** *(not from a Safari tab)*, then go to *Settings → Notifications* → **Turn on notifications on this device**.

</details>

---

## Linux

1. Open [Latest Release](https://github.com/hashdev512/wonderflix/releases/latest) and scroll down to **Assets**.
2. Download **`WonderFlix-...-x86_64.AppImage`** and move it into a personal folder (like `~/Applications`).
3. Right-click the file → **Properties → Permissions** → turn on **Executable** *(or run `chmod +x WonderFlix-*.AppImage`)*.
4. Double-click the file to open it. On first launch, WonderFlix adds itself to your app menu.

<details>
<summary>Supported systems, updates & uninstall</summary>

- **Supported systems:** Ubuntu 24.04+, Linux Mint 22+, Debian 13, Fedora 40+, openSUSE Tumbleweed, Arch and derivatives (CachyOS, EndeavourOS, Manjaro). Ubuntu 22.04 and older are not supported.
- **Updates:** automatic when the AppImage is in a writable folder (avoid `/opt`).
- **Staying signed in:** requires a keyring (KWallet or GNOME Keyring, usually preinstalled).
- **FUSE error:** `libfuse2` is not required; if it fails to start with a FUSE error, run `APPIMAGE_EXTRACT_AND_RUN=1 ./WonderFlix-*.AppImage`.
- **Uninstall:** inside WonderFlix open *Settings → Remove from the menu*, then delete the `.AppImage` file.

</details>
