import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../config/app_config.dart';
import '../core/device/dev_profile.dart';
import '../core/jellyfin/auth_api.dart';
import '../core/jellyfin/client_info.dart';
import '../core/jellyfin/jellyfin_http.dart';
import '../core/jellyfin/system_api.dart';
import '../core/platform/host_platform.dart';
import '../core/storage/profile_store.dart';
import '../features/auth/auth_service.dart';

/// Sovrascritti in `main()`.
final appConfigProvider = Provider<AppConfig>(
    (ref) => throw UnimplementedError('appConfigProvider va sovrascritto'));
final sharedPreferencesProvider = Provider<SharedPreferences>((ref) =>
    throw UnimplementedError('sharedPreferencesProvider va sovrascritto'));
final clientInfoProvider = Provider<ClientInfo>(
    (ref) => throw UnimplementedError('clientInfoProvider va sovrascritto'));

/// I profili salvati (spec K §9.1). Il DeviceId dell'installazione è quello
/// della sessione di prima, che la migrazione porta nel primo profilo. Su
/// Linux ogni accesso allo storage aggiorna [secureStorageFailingProvider].
final profileStoreProvider = Provider<ProfileStore>((ref) {
  final devInstance = devProfile();
  final linux = ref.watch(hostPlatformProvider) == HostPlatform.linux;
  return SecureProfileStore(
    key: profilesKeyFor(devInstance),
    legacyKey: sessionKeyFor(devInstance),
    legacyDeviceId: ref.watch(clientInfoProvider).deviceId,
    asBase64: linux,
    onStorageAccess: linux
        ? (ok) => ref.read(secureStorageFailingProvider.notifier).report(ok: ok)
        : null,
  );
});

/// `true` se l'ultimo accesso al portachiavi non è riuscito: su Linux serve
/// un Secret Service (KWallet o GNOME Keyring), e senza l'accesso non resta
/// salvato (spec §6.8 dell'app per Linux). Lo dice la schermata di accesso.
/// Su Windows resta `false`.
class SecureStorageStatus extends Notifier<bool> {
  @override
  bool build() => false;

  void report({required bool ok}) => state = !ok;
}

final secureStorageFailingProvider =
    NotifierProvider<SecureStorageStatus, bool>(SecureStorageStatus.new);

final jellyfinHttpProvider = Provider<JellyfinHttp>((ref) {
  final http = JellyfinHttp(
    baseUrl: ref.watch(appConfigProvider).serverUrl,
    clientInfo: ref.watch(clientInfoProvider),
  );
  ref.onDispose(() => http.dio.close());
  return http;
});

final authApiProvider =
    Provider<AuthApi>((ref) => AuthApi(ref.watch(jellyfinHttpProvider)));

final systemApiProvider =
    Provider<SystemApi>((ref) => SystemApi(ref.watch(jellyfinHttpProvider)));

final authServiceProvider = Provider<AuthService>((ref) => AuthService(
      http: ref.watch(jellyfinHttpProvider),
      api: ref.watch(authApiProvider),
      store: ref.watch(profileStoreProvider),
    ));
