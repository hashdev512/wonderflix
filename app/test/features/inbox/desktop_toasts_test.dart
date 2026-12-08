import 'package:flutter_test/flutter_test.dart';
import 'package:local_notifier/local_notifier.dart';
import 'package:wonderflix/core/platform/host_platform.dart';
import 'package:wonderflix/features/inbox/desktop_toasts_io.dart';

void main() {
  // `localNotifier` registra il suo canale alla prima notifica creata.
  TestWidgetsFlutterBinding.ensureInitialized();

  test('Windows: il tocco arriva come onClick, nessuna azione', () {
    var clicks = 0;
    final toast = desktopToast('Titolo', 'Testo', () => clicks++,
        platform: HostPlatform.windows);
    expect(toast.title, 'Titolo');
    expect(toast.body, 'Testo');
    expect(toast.actions, isNull);
    toast.onClick!();
    expect(clicks, 1);
    expect(localNotifier.listeners, isNot(contains(toast)));
  });

  test('Linux: il clic sul corpo è l\'azione "default" di libnotify', () {
    var clicks = 0;
    final toast = desktopToast('Titolo', 'Testo', () => clicks++,
        platform: HostPlatform.linux);
    expect(toast.actions!.map((a) => a.text), ['default']);
    toast.onClickAction!(0);
    expect(clicks, 1);
    expect(localNotifier.listeners, isNot(contains(toast)));
  });

  test('chiusa dall\'utente: smette di ascoltare, senza aprire', () {
    var clicks = 0;
    final toast = desktopToast('Titolo', 'Testo', () => clicks++,
        platform: HostPlatform.linux);
    expect(localNotifier.listeners, contains(toast));
    toast.onClose!(LocalNotificationCloseReason.userCanceled);
    expect(localNotifier.listeners, isNot(contains(toast)));
    expect(clicks, 0);
  });

  test('Linux: ogni chiusura smette di ascoltare (il motivo non arriva mai)',
      () {
    var clicks = 0;
    final toast = desktopToast('Titolo', 'Testo', () => clicks++,
        platform: HostPlatform.linux);
    expect(localNotifier.listeners, contains(toast));
    toast.onClose!(LocalNotificationCloseReason.unknown);
    expect(localNotifier.listeners, isNot(contains(toast)));
    expect(clicks, 0);
  });

  test('Windows: scaduta resta in ascolto (dal centro notifiche si tocca '
      'ancora)', () {
    final toast = desktopToast('Titolo', 'Testo', () {},
        platform: HostPlatform.windows);
    toast.onClose!(LocalNotificationCloseReason.timedOut);
    toast.onClose!(LocalNotificationCloseReason.unknown);
    expect(localNotifier.listeners, contains(toast));
    toast.onClose!(LocalNotificationCloseReason.userCanceled);
    expect(localNotifier.listeners, isNot(contains(toast)));
  });
}
