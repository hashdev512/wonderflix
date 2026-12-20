import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:local_notifier/local_notifier.dart';
import 'package:logging/logging.dart';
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

  test('Android: invoca showNotification con title, body, route e tag',
      () async {
    const channel = MethodChannel('wonderflix/notifications');
    final calls = <MethodCall>[];
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));

    final toasts = createToasts(platform: HostPlatform.android, channel: channel);
    toasts.show('Titolo', 'Testo', () {}, route: '/item/42', tag: 'a1');
    toasts.show('Senza rotta', 'Corpo', () {});
    await pumpEventQueue();

    expect(calls.map((c) => c.method), ['showNotification', 'showNotification']);
    expect(calls[0].arguments, {
      'title': 'Titolo',
      'body': 'Testo',
      'route': '/item/42',
      'tag': 'a1',
    });
    expect(calls[1].arguments, {
      'title': 'Senza rotta',
      'body': 'Corpo',
      'route': null,
      'tag': null,
    });
  });

  test('Android: assorbe MissingPluginException e PlatformException loggando '
      'a info su Logger(social)', () async {
    const channel = MethodChannel('test/notifications');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));

    final previousHierarchical = hierarchicalLoggingEnabled;
    final previousRootLevel = Logger.root.level;
    hierarchicalLoggingEnabled = true;
    Logger.root.level = Level.ALL;
    final records = <LogRecord>[];
    final logSub = Logger('social').onRecord.listen(records.add);
    addTearDown(() async {
      await logSub.cancel();
      Logger.root.level = previousRootLevel;
      hierarchicalLoggingEnabled = previousHierarchical;
    });

    final toasts = createToasts(platform: HostPlatform.android, channel: channel);

    messenger.setMockMethodCallHandler(
      channel,
      (_) async => throw MissingPluginException('missing'),
    );
    expect(
      () => toasts.show('Titolo', 'Testo', () {}, route: '/inbox', tag: 't1'),
      returnsNormally,
    );
    await pumpEventQueue();

    messenger.setMockMethodCallHandler(
      channel,
      (_) async => throw PlatformException(code: 'ERR', message: 'boom'),
    );
    expect(
      () => toasts.show('Titolo', 'Testo', () {}, route: '/inbox', tag: 't2'),
      returnsNormally,
    );
    await pumpEventQueue();

    expect(records.where((r) => r.level == Level.INFO), hasLength(2));
  });

  test('Android TV: non invoca il canale e non chiama onClick', () async {
    const channel = MethodChannel('wonderflix/notifications');
    final calls = <MethodCall>[];
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));

    var clicked = false;
    final toasts =
        createToasts(platform: HostPlatform.androidTv, channel: channel);
    toasts.show('Titolo', 'Testo', () => clicked = true,
        route: '/inbox', tag: 'tv1');
    await pumpEventQueue();

    expect(calls, isEmpty);
    expect(clicked, isFalse);
  });
}
