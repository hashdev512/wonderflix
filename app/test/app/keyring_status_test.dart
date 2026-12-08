import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:wonderflix/app/providers.dart';
import 'package:wonderflix/core/platform/host_platform.dart';
import 'package:wonderflix/core/storage/profile_store.dart';

import '../support/test_data.dart';

void main() {
  ProviderContainer container(HostPlatform platform) {
    final c = ProviderContainer(overrides: [
      hostPlatformProvider.overrideWithValue(platform),
      clientInfoProvider.overrideWithValue(testClientInfo),
    ]);
    addTearDown(c.dispose);
    return c;
  }

  test('su Linux un accesso non riuscito al portachiavi si vede', () {
    final c = container(HostPlatform.linux);
    final store = c.read(profileStoreProvider) as SecureProfileStore;
    expect(c.read(secureStorageFailingProvider), isFalse);

    store.onStorageAccess!(false);
    expect(c.read(secureStorageFailingProvider), isTrue);

    // Il portachiavi è tornato (es. KWallet aperto dopo): l'avviso sparisce.
    store.onStorageAccess!(true);
    expect(c.read(secureStorageFailingProvider), isFalse);
  });

  test('su Windows niente avviso: lo storage è un file cifrato con DPAPI', () {
    final c = container(HostPlatform.windows);
    final store = c.read(profileStoreProvider) as SecureProfileStore;
    expect(store.onStorageAccess, isNull);
    expect(c.read(secureStorageFailingProvider), isFalse);
  });
}
