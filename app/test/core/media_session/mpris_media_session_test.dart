import 'dart:async';

import 'package:clock/clock.dart';
import 'package:dbus/dbus.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:wonderflix/core/media_session/media_session.dart';
import 'package:wonderflix/core/media_session/mpris_mapping.dart';
import 'package:wonderflix/core/media_session/mpris_media_session.dart';

/// Un segnale mandato sul bus finto.
typedef _Signal = ({String interface, String name, List<DBusValue> values});

/// Bus di sessione finto: niente socket, così il test gira anche su Windows.
class _FakeBus extends Fake implements DBusClient {
  _FakeBus({this.reply = DBusRequestNameReply.primaryOwner, this.error});

  final DBusRequestNameReply reply;
  final Object? error;

  DBusObject? object;
  String? requestedName;
  Set<DBusRequestNameFlag>? requestFlags;
  String? releasedName;
  bool closed = false;
  final signals = <_Signal>[];

  @override
  Future<void> registerObject(DBusObject object) async {
    object.client = this;
    this.object = object;
  }

  @override
  Future<DBusRequestNameReply> requestName(String name,
      {Set<DBusRequestNameFlag> flags = const {}}) async {
    if (error != null) throw error!;
    requestedName = name;
    requestFlags = flags;
    return reply;
  }

  @override
  Future<DBusReleaseNameReply> releaseName(String name) async {
    releasedName = name;
    return DBusReleaseNameReply.released;
  }

  @override
  Future<void> emitSignal(
      {String? destination,
      required DBusObjectPath path,
      required String interface,
      required String name,
      Iterable<DBusValue> values = const []}) async {
    expect(path, DBusObjectPath(mprisObjectPath));
    signals.add((interface: interface, name: name, values: values.toList()));
  }

  @override
  Future<void> close() async => closed = true;

  /// Le proprietà cambiate nei `PropertiesChanged` del Player, in ordine.
  List<Map<String, DBusValue>> get playerChanges => [
        for (final s in signals)
          if (s.interface == 'org.freedesktop.DBus.Properties' &&
              s.name == 'PropertiesChanged' &&
              s.values[0].asString() == mprisPlayerInterface)
            s.values[1].asStringVariantDict(),
      ];
}

void main() {
  late _FakeBus bus;
  late MprisMediaSession session;
  var raised = 0;

  Future<DBusMethodResponse> call(String interface, String name,
          [List<DBusValue> values = const []]) =>
      bus.object!.handleMethodCall(DBusMethodCall(
          sender: ':1.42', interface: interface, name: name, values: values));

  Future<DBusValue> property(String name) async {
    final response =
        await bus.object!.getProperty(mprisPlayerInterface, name);
    expect(response, isA<DBusGetPropertyResponse>());
    return response.returnValues.single.asVariant();
  }

  setUp(() async {
    raised = 0;
    bus = _FakeBus();
    session = (await MprisMediaSession.start(
        client: bus, raise: () async => raised++))!;
  });

  tearDown(() => session.dispose());

  test('registra l\'oggetto e prende il nome senza mettersi in coda', () {
    expect(bus.object!.path, DBusObjectPath('/org/mpris/MediaPlayer2'));
    expect(bus.requestedName, 'org.mpris.MediaPlayer2.wonderflix');
    expect(bus.requestFlags, contains(DBusRequestNameFlag.doNotQueue));
    expect(session.handlesMediaKeys, isTrue);
  });

  test('nome già preso: null, e il client si chiude', () async {
    final taken = _FakeBus(reply: DBusRequestNameReply.exists);
    expect(
        await MprisMediaSession.start(client: taken, raise: () async {}),
        isNull);
    expect(taken.closed, isTrue);
  });

  test('bus di sessione assente: null', () async {
    final missing = _FakeBus(error: const _NoBus());
    expect(
        await MprisMediaSession.start(client: missing, raise: () async {}),
        isNull);
    expect(missing.closed, isTrue);
  });

  test('i metodi chiamati da fuori arrivano su buttons', () async {
    final buttons = <MediaButton>[];
    final sub = session.buttons.listen(buttons.add);
    addTearDown(sub.cancel);

    await session.setNextEnabled(true);
    await call(mprisPlayerInterface, 'PlayPause'); // Stopped → play
    await session.setPlaying(true);
    await call(mprisPlayerInterface, 'PlayPause'); // Playing → pause
    await call(mprisPlayerInterface, 'Next');
    await call(mprisPlayerInterface, 'Previous'); // spento: niente
    await call(mprisPlayerInterface, 'Stop');
    await pumpEventQueue();

    expect(buttons, [
      MediaButton.play,
      MediaButton.pause,
      MediaButton.next,
      MediaButton.stop,
    ]);
  });

  test('i metodi rispondono con successo, anche quelli senza effetto',
      () async {
    for (final method in ['Play', 'Pause', 'Previous', 'Stop']) {
      expect(await call(mprisPlayerInterface, method),
          isA<DBusMethodSuccessResponse>(),
          reason: method);
    }
    expect(
        await call(mprisPlayerInterface, 'Seek', [const DBusInt64(1000)]),
        isA<DBusMethodSuccessResponse>());
    expect(await call(mprisRootInterface, 'Quit'),
        isA<DBusMethodSuccessResponse>());
    expect(await call(mprisPlayerInterface, 'Boh'),
        isA<DBusMethodErrorResponse>());
    expect(await call('org.example.Altro', 'Play'),
        isA<DBusMethodErrorResponse>());
  });

  test('Raise porta avanti la finestra', () async {
    expect(await call(mprisRootInterface, 'Raise'),
        isA<DBusMethodSuccessResponse>());
    expect(raised, 1);
  });

  test('setMetadata: PropertiesChanged con un trackid nuovo ogni volta',
      () async {
    await session.setMetadata(
        title: 'Il trono di spade',
        subtitle: 'S1 E3 · Lord Snow',
        thumbnailUrl: 'https://example.org/a.jpg');
    await session.setMetadata(title: 'Il trono di spade', subtitle: 'S1 E4');

    final changes = bus.playerChanges;
    expect(changes, hasLength(2));
    final first = changes[0]['Metadata']!.asStringVariantDict();
    final second = changes[1]['Metadata']!.asStringVariantDict();
    expect(first['xesam:title']!.asString(), 'Il trono di spade');
    expect(first['xesam:artist']!.asStringArray(), ['S1 E3 · Lord Snow']);
    expect(first['mpris:artUrl']!.asString(), 'https://example.org/a.jpg');
    expect(second.containsKey('mpris:artUrl'), isFalse);
    expect(first['mpris:trackid'], isA<DBusObjectPath>());
    expect(first['mpris:trackid'], isNot(second['mpris:trackid']));
    expect((await property('Metadata')).asStringVariantDict(), second);
  });

  test('setPlaying e i pulsanti emettono solo la proprietà cambiata',
      () async {
    await session.setPlaying(true);
    await session.setPlaying(false);
    await session.setNextEnabled(true);
    await session.setPreviousEnabled(true);

    expect(bus.playerChanges, [
      {'PlaybackStatus': DBusString('Playing')},
      {'PlaybackStatus': DBusString('Paused')},
      {'CanGoNext': const DBusBoolean(true)},
      {'CanGoPrevious': const DBusBoolean(true)},
    ]);
    expect(await property('PlaybackStatus'), DBusString('Paused'));
    expect(await property('CanGoNext'), const DBusBoolean(true));
  });

  test('setTimeline: Position non si emette, la durata va nei metadati',
      () async {
    await session.setMetadata(title: 'Heat');
    bus.signals.clear();

    await session.setTimeline(
        position: const Duration(seconds: 3),
        duration: const Duration(hours: 2));
    await session.setTimeline(
        position: const Duration(seconds: 8),
        duration: const Duration(hours: 2));

    final changes = bus.playerChanges;
    // Solo il primo: la durata non è cambiata dopo.
    expect(changes, hasLength(1));
    expect(changes.single.keys, ['Metadata']);
    final metadata = changes.single['Metadata']!.asStringVariantDict();
    expect(metadata['mpris:length'],
        DBusInt64(const Duration(hours: 2).inMicroseconds));
    // Stesso elemento: stesso trackid.
    expect(await property('Position'),
        DBusInt64(const Duration(seconds: 8).inMicroseconds));
  });

  group('Seeked', () {
    var now = DateTime(2026, 12, 8, 20);

    /// I `Seeked` mandati, in microsecondi.
    List<int> seeks() => [
          for (final s in bus.signals)
            if (s.interface == mprisPlayerInterface && s.name == 'Seeked')
              s.values.single.asInt64(),
        ];

    Future<void> timeline(int seconds, {int millis = 0}) =>
        session.setTimeline(
            position: Duration(seconds: seconds, milliseconds: millis),
            duration: const Duration(hours: 2));

    void advance(Duration d) => now = now.add(d);

    test('solo quando la posizione salta rispetto a quella prevista',
        () async {
      await withClock(Clock(() => now), () async {
        await session.setMetadata(title: 'Heat');
        await session.setPlaying(true);
        // Ripresa da 10 s: un salto da 0.
        await timeline(10);
        expect(seeks(), [10000000]);

        // Riproduzione normale: 5 s dopo, 15 s. Niente segnale.
        advance(const Duration(seconds: 5));
        await timeline(15);
        // Scarto piccolo (aggiornamenti in ritardo, buffering breve).
        advance(const Duration(seconds: 1));
        await timeline(17, millis: 400);
        expect(seeks(), [10000000]);

        // Salto in avanti e indietro.
        advance(const Duration(seconds: 1));
        await timeline(60);
        advance(const Duration(seconds: 1));
        await timeline(30);
        expect(seeks(), [10000000, 60000000, 30000000]);
      });
    });

    test('in pausa la posizione non avanza: stessa posizione, niente segnale',
        () async {
      await withClock(Clock(() => now), () async {
        await session.setMetadata(title: 'Heat');
        await timeline(0);
        await session.setPlaying(true);
        advance(const Duration(seconds: 3));
        await timeline(3);
        await session.setPlaying(false);
        advance(const Duration(seconds: 20));
        await timeline(3);
        expect(seeks(), isEmpty);
        // Spostata in pausa: segnale.
        await timeline(40);
        expect(seeks(), [40000000]);
      });
    });

    test('dopo clear niente segnale', () async {
      await withClock(Clock(() => now), () async {
        await session.setMetadata(title: 'Heat');
        await session.clear();
        await timeline(100);
        expect(seeks(), isEmpty);
      });
    });
  });

  test('setTimeline dopo clear non rimette i metadati', () async {
    await session.setMetadata(title: 'Heat');
    await session.clear();
    bus.signals.clear();

    await session.setTimeline(
        position: const Duration(seconds: 3),
        duration: const Duration(hours: 2));

    expect(bus.playerChanges, isEmpty);
    expect((await property('Metadata')).asStringVariantDict(), isEmpty);
  });

  test('clear: Stopped e metadati vuoti, il nome resta', () async {
    await session.setMetadata(title: 'Heat');
    await session.setPlaying(true);
    await session.setNextEnabled(true);
    bus.signals.clear();

    await session.clear();

    final change = bus.playerChanges.single;
    expect(change['PlaybackStatus'], DBusString('Stopped'));
    expect(change['Metadata']!.asStringVariantDict(), isEmpty);
    expect(change['CanGoNext'], const DBusBoolean(false));
    expect(await property('PlaybackStatus'), DBusString('Stopped'));
    expect(bus.releasedName, isNull);
  });

  test('setParty non fa niente', () async {
    await session.setParty(3);
    expect(bus.signals, isEmpty);
  });

  test('GetAll di org.mpris.MediaPlayer2', () async {
    final response = await bus.object!.getAllProperties(mprisRootInterface);
    final props = response.returnValues.single.asStringVariantDict();
    expect(props['Identity'], DBusString('WonderFlix'));
    expect(props['CanRaise'], const DBusBoolean(true));
    expect(await bus.object!.getProperty('org.example.Altro', 'X'),
        isA<DBusMethodErrorResponse>());
  });

  test('dispose libera il nome e chiude il client', () async {
    final done = Completer<void>();
    session.buttons.listen(null, onDone: done.complete);

    await session.dispose();

    expect(bus.releasedName, 'org.mpris.MediaPlayer2.wonderflix');
    expect(bus.closed, isTrue);
    await done.future;
    // Dopo dispose niente più segnali.
    bus.signals.clear();
    await session.setPlaying(true);
    expect(bus.signals, isEmpty);
  });
}

/// Come l'errore che dà il client quando il socket del bus non c'è.
class _NoBus implements Exception {
  const _NoBus();
}
