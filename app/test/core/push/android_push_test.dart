import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:wonderflix/core/push/android_push.dart';
import 'package:wonderflix/core/push/web_push.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const channel = MethodChannel('wonderflix/push');
  const tokensChannel = EventChannel('wonderflix/push/tokens');

  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  late List<MethodCall> calls;
  late Future<Object?> Function(MethodCall call) handler;

  setUp(() {
    calls = [];
    handler = (_) async => null;
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      return handler(call);
    });
  });

  tearDown(() {
    messenger.setMockMethodCallHandler(channel, null);
    messenger.setMockStreamHandler(tokensChannel, null);
  });

  test('scope è android-fcm e isFcm è true', () {
    final push = AndroidFcmPush(tokens: const Stream<dynamic>.empty());
    expect(push.scope, 'android-fcm');
    expect(push.isFcm, isTrue);
  });

  test('availability mappa gli stati noti', () async {
    final push = AndroidFcmPush(tokens: const Stream<dynamic>.empty());
    const expected = {
      'unsupported': PushAvailability.unsupported,
      'denied': PushAvailability.denied,
      'ready': PushAvailability.ready,
      'active': PushAvailability.active,
    };

    for (final MapEntry(key: raw, value: state) in expected.entries) {
      handler = (_) async => raw;
      expect(await push.availability(), state);
    }
    expect(calls.map((c) => c.method), everyElement('availability'));
  });

  test('availability restituisce unsupported per valori sconosciuti o null',
      () async {
    final push = AndroidFcmPush(tokens: const Stream<dynamic>.empty());
    for (final raw in <Object?>[null, '', 'boh', 42]) {
      handler = (_) async => raw;
      expect(await push.availability(), PushAvailability.unsupported);
    }
  });

  test('availability restituisce unsupported su errori del canale', () async {
    final push = AndroidFcmPush(tokens: const Stream<dynamic>.empty());
    handler = (_) async => throw PlatformException(code: 'err');
    expect(await push.availability(), PushAvailability.unsupported);

    handler = (_) async => throw MissingPluginException('missing');
    expect(await push.availability(), PushAvailability.unsupported);
  });

  test('subscribe restituisce PushKeys con endpoint uguale al token', () async {
    handler = (_) async => 'fcm-token-123';
    final push = AndroidFcmPush(tokens: const Stream<dynamic>.empty());

    final keys = await push.subscribe('ignored-vapid');

    expect(calls.single.method, 'subscribe');
    expect(keys, isNotNull);
    expect(keys!.endpoint, 'fcm-token-123');
    expect(keys.p256dh, isEmpty);
    expect(keys.auth, isEmpty);
  });

  test('subscribe restituisce null per risposta null o vuota', () async {
    final push = AndroidFcmPush(tokens: const Stream<dynamic>.empty());
    for (final raw in <Object?>[null, '']) {
      handler = (_) async => raw;
      expect(await push.subscribe(''), isNull);
    }
  });

  test('unsubscribeBrowser invoca deleteToken', () async {
    final push = AndroidFcmPush(tokens: const Stream<dynamic>.empty());

    await push.unsubscribeBrowser();

    expect(calls.single.method, 'deleteToken');
  });

  test('unsubscribeBrowser ignora PlatformException e MissingPluginException',
      () async {
    final push = AndroidFcmPush(tokens: const Stream<dynamic>.empty());

    handler = (_) async => throw PlatformException(code: 'err');
    await expectLater(push.unsubscribeBrowser(), completes);

    handler = (_) async => throw MissingPluginException('missing');
    await expectLater(push.unsubscribeBrowser(), completes);
  });

  test('consumePendingToken restituisce il token oppure null se vuoto o assente',
      () async {
    final push = AndroidFcmPush(tokens: const Stream<dynamic>.empty());

    handler = (_) async => 'pending-tok';
    expect(await push.consumePendingToken(), 'pending-tok');

    handler = (_) async => '';
    expect(await push.consumePendingToken(), isNull);

    handler = (_) async => null;
    expect(await push.consumePendingToken(), isNull);

    expect(calls.map((c) => c.method), everyElement('consumePendingToken'));
  });

  test('consumePendingToken restituisce null su errori del canale', () async {
    final push = AndroidFcmPush(tokens: const Stream<dynamic>.empty());

    handler = (_) async => throw PlatformException(code: 'err');
    expect(await push.consumePendingToken(), isNull);

    handler = (_) async => throw MissingPluginException('missing');
    expect(await push.consumePendingToken(), isNull);
  });

  test('tokenRefreshes emette solo stringhe non vuote', () async {
    final controller = StreamController<dynamic>.broadcast();
    addTearDown(controller.close);
    final push = AndroidFcmPush(tokens: controller.stream);
    final events = <String>[];
    final sub = push.tokenRefreshes.listen(events.add);
    addTearDown(sub.cancel);

    controller.add(null);
    controller.add(123);
    controller.add('');
    controller.add('tok-1');
    controller.add(true);
    controller.add('tok-2');
    await pumpEventQueue();

    expect(events, ['tok-1', 'tok-2']);
  });

  test('tokenRefreshes usa di default EventChannel wonderflix/push/tokens',
      () async {
    messenger.setMockStreamHandler(
      tokensChannel,
      MockStreamHandler.inline(
        onListen: (_, sink) {
          sink.success('');
          sink.success(42);
          sink.success('tok-channel');
          sink.endOfStream();
        },
      ),
    );
    final push = AndroidFcmPush();

    expect(await push.tokenRefreshes.toList(), ['tok-channel']);
  });
}
