**English** · [Italiano](INSTALLAZIONE-ANDROID.md)

# WonderFlix on Android (phones and tablets)

WonderFlix for Android phones and tablets (`it.wonderflix.app`) is not on the Google Play Store: you download it from a fixed URL and then it updates itself inside the app.

For **Fire TV**, **Google TV**, and **Android TV**, follow the dedicated guide in [`docs/INSTALL-TV.md`](INSTALL-TV.md).

## Supported devices

Android phones and tablets (ARM architectures `armeabi-v7a` and `arm64-v8a`).

On devices without **Google Play Services** (for example some Huawei models or ROMs without Google services), WonderFlix works normally for browsing and playback, but background push notifications are not available (updates still appear in the *Notifications* inbox inside the app).

## 1. Download the APK

Open this address on your phone or tablet:

`https://hashvps.aiko.usbx.me/wonderflix/android.apk`

Alternatively, you can download `WonderFlix-Android-X.Y.Z.apk` from the latest release published on GitHub (the companion `.sha256` file verifies its integrity).

## 2. Allow "Install unknown apps" and install

1. Tap the downloaded `.apk` file from the download notification or from your device's *Files* app.
2. The first time, Android blocks the installation and offers to open settings: go to *Android Settings → Install unknown apps* and turn on the toggle for the browser (or file manager) you used.
3. Go back, confirm *Install*, and tap *Open* (or *Done*) when it finishes.

WonderFlix appears among the apps on your phone or tablet.

## 3. Sign in

When the app opens, sign in with your **username and password**, or with **Quick Connect** if you already have another device signed in (*Settings → Account → Authorize a device*).

## 4. Turn on notifications

1. Open *Settings → Notifications* and tap **Turn on notifications on this device**.
2. On **Android 13 and later**, Android asks for permission to send notifications: tap *Allow*. If you decline by mistake, you can turn it back on under *Android Settings → Apps → WonderFlix → Notifications*.
3. In the same panel, choose which types of notifications you want to receive.

If your device does not have Google Play Services (or the server has not configured Firebase FCM yet), the same panel shows *"Push notifications aren't available on this device (Google Play Services missing or server not configured)."* — this is not an app error, and you can continue using WonderFlix normally.

## Updates

When a new version is released, WonderFlix downloads it automatically and displays a banner with the **Update now** button (also available in *Settings*, at the bottom under the version).

- The first time, Android asks for permission: *Android Settings → Install unknown apps* opens — turn on **WonderFlix**, go back, and tap *Update now* (or *Update*) again.
- Confirm *Update* (or *Install*) in Android's dialog. At the end tap *Open* (WonderFlix does not restart automatically). You will not need to sign in again.
- If a version is required, WonderFlix shows a blocking screen with **Update now**.

**If the update fails** (for example Android says the app was not installed, or the signing key changed): uninstall WonderFlix from *Android Settings → Apps → WonderFlix → Uninstall* and reinstall it starting from step 1. You will need to sign in again.
