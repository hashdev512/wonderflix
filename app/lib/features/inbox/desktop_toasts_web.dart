import '../../core/platform/host_platform.dart';
import 'desktop_toasts.dart';

/// Nel sito niente notifiche di sistema.
Toasts createToasts({required HostPlatform platform}) => const _NoToasts();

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
