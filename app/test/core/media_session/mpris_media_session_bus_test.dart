// Prova la sessione su un bus D-Bus vero: un `DBusServer` privato del
// pacchetto dbus, su un socket Unix nella cartella temporanea, fa da bus di
// sessione; un secondo client fa da Plasma. Solo su Linux (la CI gira su
// Windows).
@TestOn('linux')
library;

import 'dart:io';

import 'package:dbus/dbus.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:wonderflix/core/media_session/media_session.dart';
import 'package:wonderflix/core/media_session/mpris_mapping.dart';
import 'package:wonderflix/core/media_session/mpris_media_session.dart';

void main() {
  late DBusServer server;
  late DBusAddress address;
  late DBusClient plasma;
  late DBusRemoteObject remote;
  late MprisMediaSession session;
  var raised = 0;

  setUp(() async {
    raised = 0;
    server = DBusServer();
    address =
        await server.listenAddress(DBusAddress.unix(dir: Directory.systemTemp));
    plasma = DBusClient(address);
    remote = DBusRemoteObject(plasma,
        name: mprisBusName, path: DBusObjectPath(mprisObjectPath));
    session = (await MprisMediaSession.start(
        client: DBusClient(address), raise: () async => raised++))!;
  });

  tearDown(() async {
    await session.dispose();
    await plasma.close();
    await server.close();
  });

  test('il nome è sul bus e l\'introspezione mostra le due interfacce',
      () async {
    expect(await plasma.nameHasOwner(mprisBusName), isTrue);
    final node = await remote.introspect();
    final names = node.interfaces.map((i) => i.name);
    expect(names, containsAll([mprisRootInterface, mprisPlayerInterface]));
    expect(names, contains('org.freedesktop.DBus.Properties'));
  });

  test('un secondo player con lo stesso nome non parte', () async {
    final other = DBusClient(address);
    expect(await MprisMediaSession.start(client: other, raise: () async {}),
        isNull);
  });

  test('le proprietà arrivano coi tipi giusti', () async {
    await session.setMetadata(
        title: 'Heat', subtitle: '1995', thumbnailUrl: 'https://x/y.jpg');
    await session.setTimeline(
        position: const Duration(seconds: 3),
        duration: const Duration(hours: 2));

    final root = await remote.getAllProperties(mprisRootInterface);
    expect(root['Identity'], DBusString('WonderFlix'));
    expect(root['DesktopEntry'], DBusString('it.wonderflix.WonderFlix'));

    final player = await remote.getAllProperties(mprisPlayerInterface);
    expect(player['PlaybackStatus'], DBusString('Stopped'));
    expect(player['Position'], isA<DBusInt64>());
    final metadata = player['Metadata']!.asStringVariantDict();
    expect(metadata['mpris:trackid'], isA<DBusObjectPath>());
    expect(metadata['mpris:length'],
        DBusInt64(const Duration(hours: 2).inMicroseconds));
    expect(metadata['xesam:artist']!.signature, DBusSignature('as'));
    expect(metadata['xesam:title'], DBusString('Heat'));
  });

  test('i metodi chiamati da Plasma arrivano su buttons', () async {
    final buttons = <MediaButton>[];
    final sub = session.buttons.listen(buttons.add);
    addTearDown(sub.cancel);

    await session.setPlaying(true);
    await remote.callMethod(mprisPlayerInterface, 'PlayPause', [],
        replySignature: DBusSignature(''));
    await remote.callMethod(mprisPlayerInterface, 'Next', [],
        replySignature: DBusSignature(''));
    await remote.callMethod(mprisRootInterface, 'Raise', [],
        replySignature: DBusSignature(''));
    await pumpEventQueue();

    // Next è spento: niente.
    expect(buttons, [MediaButton.pause]);
    expect(raised, 1);
  });

  test('i cambi emettono PropertiesChanged', () async {
    final changes = <DBusPropertiesChangedSignal>[];
    final sub = remote.propertiesChanged.listen(changes.add);
    addTearDown(sub.cancel);
    // La regola di match deve arrivare al bus prima dei segnali.
    await plasma.ping();

    await session.setPlaying(true);
    await session.setMetadata(title: 'Heat');

    final deadline = DateTime.now().add(const Duration(seconds: 5));
    while (changes.length < 2 && DateTime.now().isBefore(deadline)) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    expect(changes, hasLength(2));
    expect(changes[0].propertiesInterface, mprisPlayerInterface);
    expect(changes[0].changedProperties['PlaybackStatus'],
        DBusString('Playing'));
    expect(changes[1].changedProperties['Metadata']!
        .asStringVariantDict()['xesam:title'], DBusString('Heat'));
  });

  test('dispose libera il nome', () async {
    await session.dispose();
    expect(await plasma.nameHasOwner(mprisBusName), isFalse);
  });
}
