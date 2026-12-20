// Le notifiche di sistema: su Windows e su Linux `local_notifier` (toast di
// Windows, libnotify), su Android il canale nativo `wonderflix/notifications`,
// su Android TV e nel sito niente (nel sito ci sono le push del browser).
export 'desktop_toasts_io.dart' if (dart.library.js_interop) 'desktop_toasts_web.dart';

abstract interface class Toasts {
  /// Mostra una notifica; [onClick] quando la si tocca.
  /// [route] e [tag] servono su Android (rotta del tap e deduplica).
  void show(
    String title,
    String body,
    void Function() onClick, {
    String? route,
    String? tag,
  });
}
