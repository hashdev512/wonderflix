import 'package:flutter_test/flutter_test.dart';
import 'package:wonderflix/core/storage/secret_service.dart';

/// Bus di sessione finto: [owned] sono i nomi con un proprietario,
/// [activatable] quelli che il bus sa avviare. Avviare un nome lo fa
/// comparire in [owned] dopo [ownerAfterPolls] controlli di
/// `org.freedesktop.secrets` (mai, se `null`).
class _FakeBus implements SecretServiceBus {
  _FakeBus({
    Set<String>? owned,
    this.activatable = const [],
    this.ownerAfterPolls,
    this.startError,
  }) : owned = owned ?? {};

  final Set<String> owned;
  final List<String> activatable;
  final int? ownerAfterPolls;
  final Object? startError;
  final started = <String>[];
  int polls = 0;

  @override
  Future<bool> nameHasOwner(String name) async {
    if (name == secretServiceName && started.isNotEmpty) {
      polls++;
      final after = ownerAfterPolls;
      if (after != null && polls > after) owned.add(name);
    }
    return owned.contains(name);
  }

  @override
  Future<List<String>> listActivatableNames() async => activatable;

  @override
  Future<void> startServiceByName(String name) async {
    started.add(name);
    if (startError case final error?) throw error;
  }
}

void main() {
  final waits = <Duration>[];
  Future<void> noWait(Duration d) async => waits.add(d);

  setUp(waits.clear);

  test('il portachiavi già sul bus: non si avvia niente', () async {
    final bus = _FakeBus(
        owned: {secretServiceName}, activatable: ['org.kde.kwalletd6']);
    expect(await ensureSecretService(bus, delay: noWait),
        SecretServiceStatus.running);
    expect(bus.started, isEmpty);
  });

  test('portachiavi avviabile dal bus (GNOME Keyring): ci pensa libsecret',
      () async {
    final bus = _FakeBus(activatable: [secretServiceName, 'org.kde.kwalletd6']);
    expect(await ensureSecretService(bus, delay: noWait),
        SecretServiceStatus.activatable);
    expect(bus.started, isEmpty);
  });

  test('KWallet spento su Plasma: si avvia kwalletd6 e si aspetta il nome',
      () async {
    final bus = _FakeBus(
        activatable: ['org.kde.kwalletd6', 'org.kde.kwalletd5'],
        ownerAfterPolls: 3);
    expect(await ensureSecretService(bus, delay: noWait),
        SecretServiceStatus.started);
    expect(bus.started, ['org.kde.kwalletd6']);
    expect(waits, hasLength(3));
  });

  test('solo kwalletd5 (Plasma 5): si avvia quello', () async {
    final bus =
        _FakeBus(activatable: ['org.kde.kwalletd5'], ownerAfterPolls: 0);
    expect(await ensureSecretService(bus, delay: noWait),
        SecretServiceStatus.started);
    expect(bus.started, ['org.kde.kwalletd5']);
    expect(waits, isEmpty);
  });

  test('KWallet avviato ma il nome non compare: si smette dopo l\'attesa',
      () async {
    final bus = _FakeBus(activatable: ['org.kde.kwalletd6']);
    expect(
        await ensureSecretService(bus,
            wait: const Duration(seconds: 3),
            poll: const Duration(milliseconds: 100),
            delay: noWait),
        SecretServiceStatus.missing);
    expect(waits, hasLength(30));
    expect(waits.toSet(), {const Duration(milliseconds: 100)});
  });

  test('KWallet che non parte: nessun portachiavi, senza lanciare', () async {
    final bus = _FakeBus(
        activatable: ['org.kde.kwalletd6'], startError: StateError('boom'));
    expect(await ensureSecretService(bus, delay: noWait),
        SecretServiceStatus.missing);
    expect(waits, isEmpty);
  });

  test('nessun portachiavi sul bus (WM minimale, GNOME senza keyring)',
      () async {
    final bus = _FakeBus(activatable: ['org.freedesktop.Notifications']);
    expect(await ensureSecretService(bus, delay: noWait),
        SecretServiceStatus.missing);
    expect(bus.started, isEmpty);
  });
}
