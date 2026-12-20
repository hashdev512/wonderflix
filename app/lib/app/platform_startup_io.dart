import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart' show Brightness, Colors;
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:local_notifier/local_notifier.dart';
import 'package:logging/logging.dart';
import 'package:media_kit/media_kit.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:smtc_windows/smtc_windows.dart';
import 'package:window_manager/window_manager.dart';

import '../core/jellyfin/android_tv_profile.dart';
import '../core/logging/app_log.dart';
import '../core/logging/rotating_file_sink.dart';
import '../core/media_session/android_media_session.dart';
import '../core/media_session/media_session.dart';
import '../core/media_session/mpris_media_session.dart';
import '../core/media_session/smtc_media_session.dart';
import '../core/platform/host_platform.dart';
import '../core/platform/platform_info.dart';
import '../core/push/notification_taps.dart';
import '../core/storage/secret_service.dart';
import '../core/storage/secret_service_dbus.dart';
import '../core/system/desktop_entry.dart';
import '../core/system/running_appimage.dart';
import '../features/discord/discord_providers.dart';
import '../features/player/player_providers.dart';
import 'window_setup.dart';

final _log = Logger('startup');

/// Letti all'avvio su Android; `platformOverrides` li passa al provider.
DecoderCaps? _decoderCaps;

/// Pannello media di Linux, avviato in `initPlatform`; `null` altrove o se
/// il bus di sessione non c'è.
MprisMediaSession? _mpris;

/// Pannello media nativo di Android mobile, creato in `initPlatform`.
AndroidMediaSession? _androidMediaSession;

/// Eventuale rotta della notifica che ha avviato Android mobile a freddo.
String? _initialNotificationRoute;

/// Nome del dispositivo scelto sulla TV; `null` altrove o se non leggibile.
String? _tvDeviceName;

String? get tvDeviceName => _tvDeviceName;

/// Il nome dato dall'utente al Fire TV, se c'è, altrimenti il modello.
String tvDeviceNameFrom(String? settingsName, String model) {
  final name = settingsName?.trim();
  return name == null || name.isEmpty ? model : name;
}

/// Restituisce `true` se il pannello media di sistema è pronto (SMTC su
/// Windows, MPRIS su Linux, Media3 su Android mobile).
Future<bool> initPlatform(SharedPreferences prefs) async {
  // Android (mobile e TV): niente libmpv, finestra, notifiche desktop né SMTC
  // (il player usa Media3); si leggono i decoder per il profilo del dispositivo.
  if (isAndroid) {
    try {
      final map = await const MethodChannel(
        'wonderflix/player',
      ).invokeMapMethod<String, dynamic>('decoderCapabilities');
      _decoderCaps = DecoderCaps.fromMap(map ?? const {});
    } on Object catch (e) {
      // Senza decoder noti il profilo non ha direct play: tutto si transcodifica.
      _log.warning('decoder non leggibili: $e');
      _decoderCaps = DecoderCaps.fromMap(const {});
    }
    _log.info('capacità dei decoder: $_decoderCaps');
    try {
      final map = await const MethodChannel(
        'wonderflix/device',
      ).invokeMapMethod<String, String?>('name');
      _tvDeviceName = tvDeviceNameFrom(
        map?['settingsName'],
        map?['model'] ?? '',
      );
    } on Object catch (e) {
      // Si resta sul nome di rete (`hostName()`).
      _log.warning('nome del dispositivo non leggibile: $e');
    }
    if (!isAndroidTv) {
      await SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
      SystemChrome.setSystemUIOverlayStyle(
        const SystemUiOverlayStyle(
          statusBarColor: Colors.transparent,
          systemNavigationBarColor: Colors.transparent,
          statusBarIconBrightness: Brightness.light,
          systemNavigationBarIconBrightness: Brightness.light,
        ),
      );
      _initialNotificationRoute = await consumeInitialNotificationRoute();
      _androidMediaSession = AndroidMediaSession();
      return true;
    }
    return false;
  }
  final linux = currentHostPlatform() == HostPlatform.linux;
  // Su Linux il portachiavi va pronto prima della prima lettura dei profili
  // (dopo `runApp`): su Plasma si avvia KWallet se non gira (spec §6.8
  // dell'app per Linux). Intanto si prepara la finestra; al massimo qualche
  // secondo (mezzo, se di recente il portachiavi non è comparso), e non
  // lancia mai.
  final Future<SecretServiceStatus?> keyring = linux
      ? prepareSecretServiceRemembering(prefs,
          prepare: (wait) => prepareSecretService(wait: wait))
      : Future.value();
  if (linux) {
    final appImage = runningAppImagePath();
    if (appImage != null) unawaited(_installDesktopEntry(appImage));
  }
  // Carica libmpv: va fatto prima di creare qualunque Player.
  MediaKit.ensureInitialized();
  await setupWindow(prefs);

  try {
    if (linux) {
      // libnotify: il nome dell'app nelle notifiche.
      await localNotifier.setup(appName: 'WonderFlix');
    } else {
      // Notifiche di Windows con l'identità del processo e dei collegamenti
      // dell'installer (windows/runner/main.cpp, installer/wonderflix.iss):
      // `local_notifier` usa appName come AppUserModelID. `ignore` perché il
      // collegamento nel menu Start lo crea l'installer: con `requireCreate`
      // la libreria riscriverebbe il suo AppUserModelID.
      await localNotifier.setup(
          appName: 'it.wonderflix.WonderFlix',
          shortcutPolicy: ShortcutPolicy.ignore);
    }
  } on Object catch (e) {
    _log.warning('notifiche di sistema non disponibili: $e');
  }

  // Pannello media: se non si avvia, il player funziona lo stesso (senza
  // pannello e con i tasti multimediali gestiti dal player).
  if (linux) {
    _mpris = await MprisMediaSession.start(raise: () async {
      await windowManager.show();
      await windowManager.focus();
    });
    await keyring;
    return _mpris != null;
  }
  try {
    await SMTCWindows.initialize();
    return true;
  } on Object catch (e) {
    _log.warning('SMTC non disponibile: $e');
    return false;
  }
}

/// Mette l'AppImage nel menu del desktop, o ne aggiorna il percorso se è
/// stata spostata (spec §8.3 dell'app per Linux). Non blocca l'avvio e non
/// lancia: un errore finisce solo nel log.
Future<void> _installDesktopEntry(String appImage) async {
  try {
    await installDesktopEntry(
      appImagePath: appImage,
      env: environment(),
      iconBytes: () async =>
          (await rootBundle.load('assets/brand/app_icon.png'))
              .buffer
              .asUint8List(),
    );
  } on Object catch (e) {
    _log.warning('voce del menu non scritta: $e');
  }
}

List<Override> platformOverrides({required bool mediaSessionReady}) => [
  if (_decoderCaps != null) decoderCapsProvider.overrideWithValue(_decoderCaps),
  if (mediaSessionReady)
    systemMediaSessionProvider.overrideWith((ref) {
      final MediaSession session =
          _androidMediaSession ?? _mpris ?? SmtcMediaSession();
      ref.onDispose(() => unawaited(session.dispose()));
      return session;
    }),
  if (_initialNotificationRoute != null)
    initialNotificationRouteProvider
        .overrideWithValue(_initialNotificationRoute),
  if (!isAndroid) discordSessionProvider.overrideWith(createDiscordPresence),
];

RotatingFileSink? createLogSink() => RotatingFileSink(logsDirectory());

/// Su Windows i log vanno solo nel file (e, in debug, nella console). Su
/// Android TV anche in logcat (`adb logcat | grep flutter`): nel file, nella
/// cache dell'app, non si arriva senza root.
final void Function(Level, String)? logToConsole =
    isAndroid ? (level, text) => debugPrint(text) : null;

/// Nessun errore di avvio deve lasciare una finestra nascosta in giro.
Future<void> showWindowAfterStartupError() async {
  if (!isAndroid) await windowManager.show();
}

/// Chiama [onFocus] quando la finestra torna in primo piano; restituisce la
/// funzione che smette di ascoltare.
VoidCallback watchWindowFocus(VoidCallback onFocus) {
  if (isAndroid) return () {};
  final listener = _FocusListener(onFocus);
  windowManager.addListener(listener);
  return () => windowManager.removeListener(listener);
}

class _FocusListener with WindowListener {
  _FocusListener(this._onFocus);

  final VoidCallback _onFocus;

  @override
  void onWindowFocus() => _onFocus();
}
