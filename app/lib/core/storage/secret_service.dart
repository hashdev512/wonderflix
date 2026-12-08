import 'package:logging/logging.dart';
import 'package:shared_preferences/shared_preferences.dart';

final _log = Logger('keyring');

/// Il Secret Service sul bus di sessione: KWallet o GNOME Keyring. Su Linux
/// `flutter_secure_storage` (libsecret) ci salva i profili.
const secretServiceName = 'org.freedesktop.secrets';

/// I demoni di KWallet, nell'ordine in cui si provano. Su Plasma il Secret
/// Service c'è solo mentre gira KWallet, e nessun file di servizio dichiara
/// `org.freedesktop.secrets`: libsecret da solo non lo avvia ("The name is
/// not activatable"), mentre questi nomi il bus li sa avviare.
const kwalletServiceNames = ['org.kde.kwalletd6', 'org.kde.kwalletd5'];

/// Quanto si aspetta il portachiavi dopo aver avviato KWallet.
const secretServiceFullWait = Duration(seconds: 3);

/// L'attesa quando di recente il portachiavi non è comparso
/// ([prepareSecretServiceRemembering]).
const secretServiceShortWait = Duration(milliseconds: 500);

/// Per quanto si ricorda un portachiavi mancato.
const secretServiceMissingMemory = Duration(days: 7);

/// Preferenza: quando (millisecondi dall'epoca) il portachiavi è mancato.
const keyringMissingAtKey = 'keyringMissingAt';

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
  Duration wait = secretServiceFullWait,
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

/// [prepare] (il controllo del portachiavi con l'attesa data) con
/// un'attesa che si ricorda dei giri precedenti in [prefs].
///
/// Se KWallet si avvia ma non prende mai `org.freedesktop.secrets` (KWallet
/// disattivato, KeePassXC chiuso), aspettarlo per intero a ogni apertura
/// fermerebbe l'avvio per [secretServiceFullWait]. Quindi un risultato
/// [SecretServiceStatus.missing] si ricorda con la data, e per
/// [secretServiceMissingMemory] si aspetta solo [secretServiceShortWait]:
/// KWallet si avvia lo stesso, e se intanto compare si usa. La data non si
/// sposta finché vale, così dopo una settimana si riprova per intero. Un
/// portachiavi trovato la cancella; `null` (bus assente) non cambia niente.
/// Nel caso normale (portachiavi che c'è o che parte) l'attesa resta intera.
Future<SecretServiceStatus?> prepareSecretServiceRemembering(
  SharedPreferences prefs, {
  required Future<SecretServiceStatus?> Function(Duration wait) prepare,
  DateTime Function()? now,
}) async {
  final clock = now ?? DateTime.now;
  final at = prefs.getInt(keyringMissingAtKey);
  final since = at == null
      ? null
      : clock().difference(DateTime.fromMillisecondsSinceEpoch(at));
  final recent = since != null &&
      !since.isNegative &&
      since < secretServiceMissingMemory;
  if (recent) {
    _log.info('portachiavi mancato di recente: attesa breve');
  }
  final status =
      await prepare(recent ? secretServiceShortWait : secretServiceFullWait);
  try {
    switch (status) {
      case null:
        break;
      case SecretServiceStatus.missing:
        if (!recent) {
          await prefs.setInt(
              keyringMissingAtKey, clock().millisecondsSinceEpoch);
        }
      case SecretServiceStatus.running ||
            SecretServiceStatus.activatable ||
            SecretServiceStatus.started:
        if (at != null) await prefs.remove(keyringMissingAtKey);
    }
  } on Object catch (e) {
    _log.fine('preferenza del portachiavi non salvata: $e');
  }
  return status;
}
