// Le notifiche di sistema: su Windows e su Linux `local_notifier` (toast di
// Windows, libnotify), nel sito niente (lì ci sono le push del browser).
export 'desktop_toasts_io.dart' if (dart.library.js_interop) 'desktop_toasts_web.dart';

abstract interface class Toasts {
  /// Mostra una notifica; [onClick] quando la si tocca.
  void show(String title, String body, void Function() onClick);
}
