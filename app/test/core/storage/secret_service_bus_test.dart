// Il controllo del portachiavi su un bus D-Bus vero: un `DBusServer` privato
// del pacchetto dbus, su un socket Unix nella cartella temporanea, fa da bus
// di sessione. Lì nessun nome si avvia da solo. Solo su Linux (la CI gira su
// Windows).
@TestOn('linux')
library;

import 'dart:io';

import 'package:dbus/dbus.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:wonderflix/core/storage/secret_service.dart';
import 'package:wonderflix/core/storage/secret_service_dbus.dart';

void main() {
  late DBusServer server;
  late DBusAddress address;
  late DBusClient client;

  setUp(() async {
    server = DBusServer();
    address =
        await server.listenAddress(DBusAddress.unix(dir: Directory.systemTemp));
    client = DBusClient(address);
  });

  tearDown(() async {
    await client.close();
    await server.close();
  });

  test('qualcuno ha il nome del Secret Service: già attivo', () async {
    final keyring = DBusClient(address);
    addTearDown(keyring.close);
    await keyring.requestName(secretServiceName);

    expect(await prepareSecretService(client: client),
        SecretServiceStatus.running);
  });

  test('bus senza portachiavi né KWallet: manca, senza lanciare', () async {
    expect(await prepareSecretService(client: client),
        SecretServiceStatus.missing);
  });

  test('bus che non c\'è: null, senza lanciare', () async {
    final gone = DBusClient(DBusAddress.unix(
        path: '${Directory.systemTemp.path}/wonderflix-nessun-bus'));
    addTearDown(gone.close);
    expect(await prepareSecretService(client: gone), isNull);
  });
}
