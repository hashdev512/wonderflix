import 'package:logging/logging.dart';

final _log = Logger('keyring');

/// Il Secret Service sul bus di sessione: KWallet o GNOME Keyring. Su Linux
/// `flutter_secure_storage` (libsecret) ci salva i profili.
const secretServiceName = 'org.freedesktop.secrets';

/// I demoni di KWallet, nell'ordine in cui si provano. Su Plasma il Secret
/// Service c'è solo mentre gira KWallet, e nessun file di servizio dichiara
/// `org.freedesktop.secrets`: libsecret da solo non lo avvia ("The name is
/// not activatable"), mentre questi nomi il bus li sa avviare.
const kwalletServiceNames = ['org.kde.kwalletd6', 'org.kde.kwalletd5'];

/// Le chiamate al bus di sessione che servono a [ensureSecretService]. Nei
/// test un bus finto: così girano uguali su Windows (CI) e su Linux.
abstract interface class SecretServiceBus {
  Future<bool> nameHasOwner(String name);

  Future<List<String>> listActivatableNames();

  Future<void> startServiceByName(String name);
}

enum SecretServiceStatus {
  /// Già sul bus.
  running,

  /// Non gira, ma il bus lo avvia alla prima richiesta (GNOME Keyring).
  activatable,

  /// Non girava: avviato qui con KWallet.
  started,

  /// Nessun Secret Service: l'accesso non resta salvato (spec §6.8).
  missing,
}

/// Prima di leggere i profili su Linux: se il Secret Service non c'è e non
/// si avvia da solo, avvia KWallet e aspetta fino a [wait] che compaia
/// (un controllo ogni [poll]; [delay] nei test non aspetta). Gli errori del
/// bus in [SecretServiceBus.nameHasOwner] e
/// [SecretServiceBus.listActivatableNames] arrivano a chi chiama; un KWallet
/// che non parte dà [SecretServiceStatus.missing].
Future<SecretServiceStatus> ensureSecretService(
  SecretServiceBus bus, {
  Duration wait = const Duration(seconds: 3),
  Duration poll = const Duration(milliseconds: 100),
  Future<void> Function(Duration)? delay,
}) async {
  if (await bus.nameHasOwner(secretServiceName)) {
    _log.info('portachiavi già attivo');
    return SecretServiceStatus.running;
  }
  final activatable = await bus.listActivatableNames();
  if (activatable.contains(secretServiceName)) {
    _log.info('portachiavi non attivo, lo avvia il bus alla prima richiesta');
    return SecretServiceStatus.activatable;
  }
  final kwallet = kwalletServiceNames.where(activatable.contains).firstOrNull;
  if (kwallet == null) {
    _log.warning('nessun portachiavi sul bus di sessione '
        '(serve KWallet o GNOME Keyring): l\'accesso non resterà salvato');
    return SecretServiceStatus.missing;
  }
  _log.info('portachiavi non attivo: avvio $kwallet');
  try {
    await bus.startServiceByName(kwallet);
  } on Object catch (e) {
    _log.warning('$kwallet non avviato: $e');
    return SecretServiceStatus.missing;
  }
  final sleep = delay ?? Future<void>.delayed;
  final attempts = wait.inMicroseconds ~/ poll.inMicroseconds;
  for (var i = 0;; i++) {
    if (await bus.nameHasOwner(secretServiceName)) {
      _log.info('portachiavi avviato con $kwallet');
      return SecretServiceStatus.started;
    }
    if (i >= attempts) break;
    await sleep(poll);
  }
  _log.warning('$kwallet avviato, ma il portachiavi non è comparso '
      'entro ${wait.inSeconds} s');
  return SecretServiceStatus.missing;
}
