import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:wonderflix/core/push/notification_taps.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('initialNotificationRouteProvider vale null di default', () {
    final container = ProviderContainer.test();
    expect(container.read(initialNotificationRouteProvider), isNull);
  });

  group('sanitizeNotificationRoute', () {
    const validRoutes = [
      '/home',
      '/home/',
      '/movies',
      '/series',
      '/mylist',
      '/history',
      '/requests',
      '/requests?tab=pending',
      '/calendar',
      '/search',
      '/settings',
      '/admin',
      '/admin?tab=downloads',
      '/friends',
      '/inbox',
      '/item/123',
      '/item/123?season=2',
      '/person/p1',
      '/people',
      '/people?q=nolan',
      '/collection/c1',
      '/match/room1',
      '/tmdb/movie/123',
    ];

    for (final route in validRoutes) {
      test('mantiene la rotta valida: $route', () {
        expect(sanitizeNotificationRoute(route), route);
      });
    }

    const invalidRoutes = <String?>[
      null,
      '',
      'home',
      'inbox',
      ' /home',
      '//evil.com/home',
      '//home',
      r'/home\evil',
      r'/\evil',
      'https://evil.com/home',
      'http://[::1',
      'javascript:alert(1)',
      'intent://host/home',
      '/item/../login',
      '/home/..',
      '/../inbox',
      '/login',
      '/profiles',
      '/splash',
      '/unreachable',
      '/invite/abc',
      '/play/123',
      '/recommend',
      '/rate',
      '/homepage',
      '/settings2',
      '/',
      '/item',
      '/item/',
      '/tmdb/',
      '/unknown',
    ];

    for (final raw in invalidRoutes) {
      test('ripiega su /inbox per input non valido: $raw', () {
        expect(sanitizeNotificationRoute(raw), '/inbox');
      });
    }
  });

  group('consumeInitialNotificationRoute', () {
    const defaultChannel = MethodChannel('wonderflix/notifications');
    const customChannel = MethodChannel('test/notifications');

    tearDown(() {
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(defaultChannel, null);
      messenger.setMockMethodCallHandler(customChannel, null);
    });

    test('usa il canale di default e invoca consumeInitialRoute', () async {
      final calls = <String>[];
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(defaultChannel, (call) async {
            calls.add(call.method);
            return '/item/123?season=2';
          });

      expect(await consumeInitialNotificationRoute(), '/item/123?season=2');
      expect(calls, ['consumeInitialRoute']);
    });

    test('sanifica una rotta non valida o esterna in /inbox', () async {
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      for (final raw in ['https://evil.com/home', '/login', '/item/../admin']) {
        messenger.setMockMethodCallHandler(
          customChannel,
          (_) async => raw,
        );
        expect(
          await consumeInitialNotificationRoute(channel: customChannel),
          '/inbox',
          reason: 'raw=$raw',
        );
      }
    });

    test('restituisce null se il nativo risponde null o stringa vuota',
        () async {
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      for (final raw in [null, '']) {
        messenger.setMockMethodCallHandler(
          customChannel,
          (_) async => raw,
        );
        expect(
          await consumeInitialNotificationRoute(channel: customChannel),
          isNull,
          reason: 'raw=$raw',
        );
      }
    });

    test('restituisce null su MissingPluginException e PlatformException',
        () async {
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      for (final error in [
        MissingPluginException('missing'),
        PlatformException(code: 'ERR', message: 'boom'),
      ]) {
        messenger.setMockMethodCallHandler(
          customChannel,
          (_) async => throw error,
        );
        expect(
          await consumeInitialNotificationRoute(channel: customChannel),
          isNull,
          reason: 'error=${error.runtimeType}',
        );
      }
    });
  });

  group('notificationTapStream', () {
    test('sanifica le rotte e ignora stringhe vuote e non-stringhe', () async {
      final controller = StreamController<dynamic>();
      addTearDown(controller.close);

      final received = <String>[];
      final sub = notificationTapStream(events: controller.stream)
          .listen(received.add);
      addTearDown(sub.cancel);

      controller
        ..add('/item/42?season=1')
        ..add('')
        ..add(null)
        ..add(123)
        ..add({'route': '/home'})
        ..add('https://evil.com/home')
        ..add('/login')
        ..add('/requests?tab=pending');
      await pumpEventQueue();

      expect(received, [
        '/item/42?season=1',
        '/inbox',
        '/inbox',
        '/requests?tab=pending',
      ]);
    });

    test('si collega all\'EventChannel wonderflix/notifications/taps',
        () async {
      const eventChannel = EventChannel('wonderflix/notifications/taps');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      var listened = false;
      var cancelled = false;
      messenger.setMockStreamHandler(
        eventChannel,
        MockStreamHandler.inline(
          onListen: (arguments, events) {
            listened = true;
            events
              ..success('/match/room1')
              ..success('')
              ..success(null)
              ..success(7)
              ..success({'r': '/home'})
              ..success('https://evil.com/home')
              ..success('/admin?tab=downloads');
          },
          onCancel: (arguments) {
            cancelled = true;
          },
        ),
      );
      addTearDown(() => messenger.setMockStreamHandler(eventChannel, null));

      final received = <String>[];
      final sub = notificationTapStream().listen(received.add);
      await pumpEventQueue();

      expect(listened, isTrue);
      expect(received, [
        '/match/room1',
        '/inbox',
        '/admin?tab=downloads',
      ]);

      await sub.cancel();
      expect(cancelled, isTrue);
    });
  });
}
