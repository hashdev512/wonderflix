import 'dart:async';

import 'package:dbus/dbus.dart';
import 'package:logging/logging.dart';

import 'secret_service.dart';

final _log = Logger('keyring');

/// [SecretServiceBus] su un bus D-Bus vero.
class DBusSecretServiceBus implements SecretServiceBus {
  DBusSecretServiceBus(this._client);

  final DBusClient _client;

  @override
  Future<bool> nameHasOwner(String name) => _client.nameHasOwner(name);

  @override
  Future<List<String>> listActivatableNames() =>
      _client.listActivatableNames();

  @override
  Future<void> startServiceByName(String name) =>
      _client.startServiceByName(name);
}

/// All'avvio su Linux, prima della prima lettura dei profili: vedi
/// [ensureSecretService], che aspetta il portachiavi fino a [wait]. Mai più
/// di [timeout] (di default [wait] più un secondo), così l'avvio non resta
/// appeso a un bus che non risponde; `null` se il bus di sessione non c'è o
/// non risponde in tempo. Non lancia mai.
///
/// [client] nei test è un bus privato, e resta aperto; senza, si apre il bus
/// di sessione e si chiude alla fine.
Future<SecretServiceStatus?> prepareSecretService({
  DBusClient? client,
  Duration wait = secretServiceFullWait,
  Duration? timeout,
}) async {
  DBusClient? bus;
  try {
    bus = client ?? DBusClient.session();
    return await ensureSecretService(DBusSecretServiceBus(bus), wait: wait)
        .timeout(timeout ?? wait + const Duration(seconds: 1));
  } on TimeoutException {
    _log.warning('il bus di sessione non risponde: portachiavi non '
        'controllato');
    return null;
  } on Object catch (e) {
    _log.warning('portachiavi non controllato: $e');
    return null;
  } finally {
    if (client == null && bus != null) {
      unawaited(bus.close().catchError((Object e) {
        _log.fine('chiusura del bus: $e');
      }));
    }
  }
}
