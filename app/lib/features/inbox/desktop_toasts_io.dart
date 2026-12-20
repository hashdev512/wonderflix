import 'dart:async';

import 'package:flutter/services.dart';
import 'package:local_notifier/local_notifier.dart';
import 'package:logging/logging.dart';

import '../../core/platform/host_platform.dart';
import 'desktop_toasts.dart';

final _log = Logger('social');

Toasts createToasts({
  required HostPlatform platform,
  MethodChannel channel = const MethodChannel('wonderflix/notifications'),
}) => switch (platform) {
  HostPlatform.windows || HostPlatform.linux => _DesktopToasts(platform),
  HostPlatform.android => _AndroidToasts(channel),
  HostPlatform.androidTv || HostPlatform.web => const _NoToasts(),
};

/// L'azione che libnotify manda quando si tocca il corpo della notifica:
/// Plasma e GNOME non la mostrano come pulsante.
const _defaultAction = 'default';

/// La notifica [title] / [body]; [onClick] quando la si tocca. Su Linux
/// `local_notifier` non manda `onClick`, solo le azioni: il tocco arriva
/// come azione [_defaultAction].
LocalNotification desktopToast(
  String title,
  String body,
  void Function() onClick, {
  required HostPlatform platform,
}) {
  final linux = platform == HostPlatform.linux;
  final toast = LocalNotification(
    title: title,
    body: body,
    actions: linux ? [LocalNotificationAction(text: _defaultAction)] : null,
  );
  // `local_notifier` tiene ogni notifica tra i suoi ascoltatori finché non
  // la si toglie. Su Windows, scaduta resta: dal centro notifiche si può
  // ancora toccare.
  void clicked() {
    localNotifier.removeListener(toast);
    onClick();
  }

  if (linux) {
    toast.onClickAction = (_) => clicked();
  } else {
    toast.onClick = clicked;
  }
  // Su Linux `local_notifier` non dà mai il motivo della chiusura (sempre
  // `unknown`): si smette di ascoltare a ogni chiusura, se no gli ascoltatori
  // crescerebbero all'infinito. Un clic arriva prima della chiusura
  // (libnotify riceve ActionInvoked, poi NotificationClosed).
  toast.onClose = (reason) {
    if (linux || reason == LocalNotificationCloseReason.userCanceled) {
      localNotifier.removeListener(toast);
    }
  };
  return toast;
}

class _DesktopToasts implements Toasts {
  const _DesktopToasts(this._platform);

  final HostPlatform _platform;

  @override
  void show(
    String title,
    String body,
    void Function() onClick, {
    String? route,
    String? tag,
  }) {
    final toast = desktopToast(title, body, onClick, platform: _platform);
    // Una notifica che non parte non deve fermare l'app.
    unawaited(toast.show().catchError((Object error) {
      _log.info('notifica di sistema non mostrata: ${error.runtimeType}');
    }));
  }
}

class _AndroidToasts implements Toasts {
  const _AndroidToasts(this._channel);

  final MethodChannel _channel;

  @override
  void show(
    String title,
    String body,
    void Function() onClick, {
    String? route,
    String? tag,
  }) {
    // Su Android il tocco arriva dal canale `wonderflix/notifications/taps`;
    // [onClick] non viene invocato qui.
    unawaited(_show(title, body, route, tag));
  }

  Future<void> _show(
    String title,
    String body,
    String? route,
    String? tag,
  ) async {
    try {
      await _channel.invokeMethod<void>('showNotification', <String, Object?>{
        'title': title,
        'body': body,
        'route': route,
        'tag': tag,
      });
    } on MissingPluginException catch (error) {
      _log.info('notifica Android non mostrata: ${error.runtimeType}');
    } on PlatformException catch (error) {
      _log.info('notifica Android non mostrata: ${error.runtimeType}');
    } on Object catch (error) {
      _log.info('notifica Android non mostrata: ${error.runtimeType}');
    }
  }
}

class _NoToasts implements Toasts {
  const _NoToasts();

  @override
  void show(
    String title,
    String body,
    void Function() onClick, {
    String? route,
    String? tag,
  }) {}
}
