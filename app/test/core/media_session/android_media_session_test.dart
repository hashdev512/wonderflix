import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:logging/logging.dart';
import 'package:wonderflix/core/media_session/android_media_session.dart';
import 'package:wonderflix/core/media_session/media_session.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const channel = MethodChannel('wonderflix/media_session');
  const eventChannel = MethodChannel('wonderflix/media_session/buttons');

  late List<MethodCall> calls;
  late Object? Function(MethodCall call) handler;
  late StreamController<dynamic> buttonsController;
  late AndroidMediaSession session;

  setUp(() {
    calls = [];
    handler = (_) => null;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          calls.add(call);
          return handler(call);
        });
    buttonsController = StreamController<dynamic>.broadcast();
    session = AndroidMediaSession(
      channel: channel,
      buttons: buttonsController.stream,
    );
  });

  tearDown(() async {
    await session.dispose();
    await buttonsController.close();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
  });

  test('handlesMediaKeys è true e implementa MediaSession', () {
    expect(session, isA<MediaSession>());
    expect(session.handlesMediaKeys, isTrue);
  });

  test(
    'il costruttore di default non lancia e non invoca canali prima dell\'ascolto',
    () async {
      final eventCalls = <MethodCall>[];
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(eventChannel, (call) async {
        eventCalls.add(call);
        return null;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(eventChannel, null));

      final defaultSession = AndroidMediaSession();
      addTearDown(defaultSession.dispose);
      await pumpEventQueue();

      expect(calls, isEmpty);
      expect(eventCalls, isEmpty);
    },
  );

  test(
    'setMetadata invia titolo, sottotitolo e thumbnailUrl anche quando null',
    () async {
      await session.setMetadata(
        title: 'Heat',
        subtitle: 'Film · 1995',
        thumbnailUrl: 'https://example.org/heat.jpg',
      );
      await session.setMetadata(title: 'Il trono di spade');

      expect(calls, hasLength(2));
      expect(calls[0].method, 'setMetadata');
      expect(calls[0].arguments, {
        'title': 'Heat',
        'subtitle': 'Film · 1995',
        'thumbnailUrl': 'https://example.org/heat.jpg',
      });
      expect(calls[1].method, 'setMetadata');
      expect(calls[1].arguments, {
        'title': 'Il trono di spade',
        'subtitle': null,
        'thumbnailUrl': null,
      });
    },
  );

  test('setPlaying invia playing true e false', () async {
    await session.setPlaying(true);
    await session.setPlaying(false);

    expect(calls.map((c) => c.method), ['setPlaying', 'setPlaying']);
    expect(calls[0].arguments, {'playing': true});
    expect(calls[1].arguments, {'playing': false});
  });

  test('setTimeline invia positionMs e durationMs in millisecondi', () async {
    await session.setTimeline(
      position: const Duration(seconds: 90, milliseconds: 250),
      duration: const Duration(hours: 2, minutes: 50),
    );

    expect(calls, hasLength(1));
    expect(calls.single.method, 'setTimeline');
    expect(calls.single.arguments, {
      'positionMs': 90250,
      'durationMs': 10200000,
    });
  });

  test('setNextEnabled e setPreviousEnabled inviano enabled', () async {
    await session.setNextEnabled(true);
    await session.setNextEnabled(false);
    await session.setPreviousEnabled(true);
    await session.setPreviousEnabled(false);

    expect(calls.map((c) => c.method), [
      'setNextEnabled',
      'setNextEnabled',
      'setPreviousEnabled',
      'setPreviousEnabled',
    ]);
    expect(calls.map((c) => c.arguments), [
      {'enabled': true},
      {'enabled': false},
      {'enabled': true},
      {'enabled': false},
    ]);
  });

  test('setParty non fa niente', () async {
    await session.setParty(3);
    await session.setParty(null);

    expect(calls, isEmpty);
  });

  test('clear invia clear senza argomenti', () async {
    await session.clear();

    expect(calls, hasLength(1));
    expect(calls.single.method, 'clear');
    expect(calls.single.arguments, isNull);
  });

  test('mappa i pulsanti validi su buttons', () async {
    final buttons = <MediaButton>[];
    final sub = session.buttons.listen(buttons.add);
    addTearDown(sub.cancel);

    for (final raw in ['play', 'pause', 'next', 'previous', 'stop']) {
      buttonsController.add(raw);
    }
    await pumpEventQueue();

    expect(buttons, [
      MediaButton.play,
      MediaButton.pause,
      MediaButton.next,
      MediaButton.previous,
      MediaButton.stop,
    ]);
  });

  test(
    'ignora valori sconosciuti o non validi su buttons senza lanciare',
    () async {
      final buttons = <MediaButton>[];
      final sub = session.buttons.listen(buttons.add);
      addTearDown(sub.cancel);

      for (final raw in [
        'unknown',
        '',
        null,
        42,
        {'button': 'play'},
        true,
        ['play'],
      ]) {
        buttonsController.add(raw);
      }
      buttonsController.add('next');
      await pumpEventQueue();

      expect(buttons, [MediaButton.next]);
    },
  );

  test(
    'gestisce in modo difensivo gli errori sullo stream dei pulsanti',
    () async {
      final buttons = <MediaButton>[];
      final errors = <Object>[];
      final sub = session.buttons.listen(buttons.add, onError: errors.add);
      addTearDown(sub.cancel);

      buttonsController.addError(PlatformException(code: 'ERR', message: 'ko'));
      buttonsController.addError(StateError('boom'));
      buttonsController.add('pause');
      await pumpEventQueue();

      expect(errors, isEmpty);
      expect(buttons, [MediaButton.pause]);
    },
  );

  test('buttons è uno stream broadcast: più ascoltatori ricevono gli eventi',
      () async {
    expect(session.buttons.isBroadcast, isTrue);

    final first = <MediaButton>[];
    final second = <MediaButton>[];
    final sub1 = session.buttons.listen(first.add);
    final sub2 = session.buttons.listen(second.add);
    addTearDown(sub1.cancel);
    addTearDown(sub2.cancel);

    buttonsController.add('play');
    buttonsController.add('stop');
    await pumpEventQueue();

    expect(first, [MediaButton.play, MediaButton.stop]);
    expect(second, [MediaButton.play, MediaButton.stop]);
  });

  test('ascolta EventChannel di default e inoltra i pulsanti', () async {
    final eventCalls = <MethodCall>[];
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(eventChannel, (call) async {
      eventCalls.add(call);
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(eventChannel, null));

    final eventSession = AndroidMediaSession(channel: channel);
    addTearDown(eventSession.dispose);

    final buttons = <MediaButton>[];
    final sub = eventSession.buttons.listen(buttons.add);
    addTearDown(sub.cancel);
    await pumpEventQueue();

    expect(eventCalls.map((c) => c.method), contains('listen'));

    await messenger.handlePlatformMessage(
      'wonderflix/media_session/buttons',
      const StandardMethodCodec().encodeSuccessEnvelope('play'),
      (_) {},
    );
    await pumpEventQueue();

    expect(buttons, [MediaButton.play]);

    await eventSession.dispose();
    await pumpEventQueue();

    expect(eventCalls.map((c) => c.method), contains('cancel'));
  });

  group('errori MethodChannel', () {
    for (final entry in <(String, Object)>[
      ('PlatformException', PlatformException(code: 'ERR', message: 'boom')),
      ('MissingPluginException', MissingPluginException('missing')),
    ]) {
      final label = entry.$1;
      final error = entry.$2;

      test(
        '$label viene catturata e loggata a WARNING su ogni chiamata',
        () async {
          final previousHierarchical = hierarchicalLoggingEnabled;
          final previousRootLevel = Logger.root.level;
          hierarchicalLoggingEnabled = true;
          Logger.root.level = Level.ALL;
          final records = <LogRecord>[];
          final logSub = Logger('media_session').onRecord.listen(records.add);
          addTearDown(() async {
            await logSub.cancel();
            Logger.root.level = previousRootLevel;
            hierarchicalLoggingEnabled = previousHierarchical;
          });

          handler = (_) => throw error;

          await session.setMetadata(title: 'Heat');
          await session.setPlaying(true);
          await session.setTimeline(
            position: const Duration(seconds: 5),
            duration: const Duration(minutes: 1),
          );
          await session.setNextEnabled(true);
          await session.setPreviousEnabled(true);
          await session.clear();
          await session.dispose();
          await pumpEventQueue();

          expect(calls.map((c) => c.method), [
            'setMetadata',
            'setPlaying',
            'setTimeline',
            'setNextEnabled',
            'setPreviousEnabled',
            'clear',
            'dispose',
          ]);
          expect(records, hasLength(7));
          for (final record in records) {
            expect(record.loggerName, 'media_session');
            expect(record.level, Level.WARNING);
          }
        },
      );
    }
  });

  test(
    'dispose chiude buttons, cancella la sottoscrizione e blocca chiamate successive',
    () async {
      var cancelled = false;
      final source = StreamController<dynamic>.broadcast(
        onCancel: () => cancelled = true,
      );
      addTearDown(source.close);

      final localSession = AndroidMediaSession(
        channel: channel,
        buttons: source.stream,
      );
      final done = Completer<void>();
      final sub = localSession.buttons.listen(null, onDone: done.complete);
      addTearDown(sub.cancel);
      await pumpEventQueue();

      expect(cancelled, isFalse);

      await localSession.dispose();
      await done.future;

      expect(cancelled, isTrue);
      expect(calls.map((c) => c.method), ['dispose']);

      calls.clear();
      await localSession.setMetadata(title: 'Heat');
      await localSession.setPlaying(true);
      await localSession.setTimeline(
        position: const Duration(seconds: 1),
        duration: const Duration(seconds: 10),
      );
      await localSession.setNextEnabled(true);
      await localSession.setPreviousEnabled(true);
      await localSession.clear();
      await localSession.dispose();

      expect(calls, isEmpty);
    },
  );

  test('eventi emessi sulla sorgente dopo dispose non causano errori', () async {
    final buttons = <MediaButton>[];
    final done = Completer<void>();
    final sub = session.buttons.listen(buttons.add, onDone: done.complete);
    addTearDown(sub.cancel);
    await pumpEventQueue();

    await session.dispose();
    await done.future;

    buttonsController.add('play');
    buttonsController.add('next');
    await pumpEventQueue();

    expect(buttons, isEmpty);
  });
}
