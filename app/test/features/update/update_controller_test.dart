import 'dart:io';

import 'package:fake_async/fake_async.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:logging/logging.dart';
import 'package:pub_semver/pub_semver.dart';
import 'package:wonderflix/app/providers.dart';
import 'package:wonderflix/core/jellyfin/client_info.dart';
import 'package:wonderflix/core/platform/host_platform.dart';
import 'package:wonderflix/core/platform/tv_provider.dart';
import 'package:wonderflix/features/update/release_info.dart';
import 'package:wonderflix/features/update/update_controller.dart';

import '../../support/pump_app.dart';
import '../../support/update_fakes.dart';

void main() {
  late FakeGitHubReleasesApi api;
  late Directory downloads;
  late List<File> installed;
  // Gli hash passati al lanciatore, uno per avvio.
  late List<String?> installedSha256;
  // Esiti del lanciatore finto, in ordine; finiti, `started`.
  late List<InstallOutcome> outcomes;
  late List<Uri> opened;

  setUp(() {
    api = FakeGitHubReleasesApi();
    downloads = Directory.systemTemp.createTempSync('wf_update_');
    installed = [];
    installedSha256 = [];
    outcomes = [];
    opened = [];
  });

  tearDown(() {
    if (downloads.existsSync()) downloads.deleteSync(recursive: true);
  });

  // Fuori dai test Linux, Windows: il sistema su cui girano i test non conta.
  ProviderContainer container(
          {String version = '0.1.0',
          bool enabled = true,
          bool tv = false,
          HostPlatform platform = HostPlatform.windows,
          String? appImage,
          Future<InstallOutcome> Function(File file, String? sha256)?
              install}) =>
      ProviderContainer.test(overrides: [
        androidTvProvider.overrideWithValue(tv),
        hostPlatformProvider
            .overrideWithValue(tv ? HostPlatform.androidTv : platform),
        appImagePathProvider.overrideWithValue(appImage),
        appConfigProvider.overrideWithValue(testAppConfig),
        clientInfoProvider.overrideWithValue(ClientInfo(
            client: 'WonderFlix', device: 'PC', deviceId: 'd', version: version)),
        githubReleasesApiProvider.overrideWithValue(api),
        updateChecksEnabledProvider.overrideWithValue(enabled),
        updateDownloadDirectoryProvider.overrideWithValue(downloads),
        installUpdateProvider.overrideWithValue(install ??
            (file, sha256) async {
              installed.add(file);
              installedSha256.add(sha256);
              return outcomes.isEmpty
                  ? InstallOutcome.started
                  : outcomes.removeAt(0);
            }),
        openUrlProvider.overrideWithValue((uri) async {
          opened.add(uri);
          return true;
        }),
      ]);

  Future<UpdateState> checked(ProviderContainer c) async {
    c.read(updateControllerProvider);
    await c.read(updateControllerProvider.notifier).check();
    return c.read(updateControllerProvider);
  }

  test('versione più nuova: scarica, verifica e segnala pronto', () async {
    api.latest = latestJson('0.2.0');
    final state = await checked(container());
    expect(state.release!.version, Version(0, 2, 0));
    expect(state.mandatory, isFalse);
    expect(state.ready, isTrue);
    expect(state.installer!.path, endsWith('WonderFlix-Setup-0.2.0.exe'));
    expect(state.installer!.readAsBytesSync(), [1, 2, 3]);
    expect(File('${state.installer!.path}.part').existsSync(), isFalse);
  });

  test('stessa versione o più vecchia: niente da fare', () async {
    api.latest = latestJson('0.1.0');
    final state = await checked(container());
    expect(state.release, isNull);
    expect(api.downloads, 0);
  });

  test('nessuna release (404): niente da fare', () async {
    api.latest = null;
    expect((await checked(container())).release, isNull);
  });

  test('nessuna release utilizzabile: una riga nel log', () async {
    final records = <LogRecord>[];
    Logger.root.level = Level.ALL;
    final sub = Logger.root.onRecord.listen(records.add);
    addTearDown(sub.cancel);
    api.latest = null;
    await checked(container());
    expect(records.map((r) => r.message),
        contains('nessuna release utilizzabile su owner/repo'));
  });

  test('min-version sopra la versione installata: obbligatorio', () async {
    api.latest = latestJson('0.2.0',
        body: 'Importante <!-- wonderflix:min-version=0.2.0 -->');
    final state = await checked(container());
    expect(state.mandatory, isTrue);
    expect(state.ready, isTrue);
    expect(state.release!.notes, 'Importante');
  });

  test('min-version già soddisfatta: facoltativo', () async {
    api.latest = latestJson('0.2.0',
        body: '<!-- wonderflix:min-version=0.1.0 -->');
    expect((await checked(container())).mandatory, isFalse);
  });

  test('SHA-256 diverso: file eliminato, nessun aggiornamento, avviso nel log',
      () async {
    final records = <LogRecord>[];
    Logger.root.level = Level.ALL;
    final sub = Logger.root.onRecord.listen(records.add);
    addTearDown(sub.cancel);
    api.latest = latestJson('0.2.0');
    api.installerBytes = const [9, 9, 9];
    final state = await checked(container());
    expect(state.release, isNull);
    expect(downloads.listSync(), isEmpty);
    expect(records.where((r) => r.level == Level.WARNING), isNotEmpty);
  });

  test('installer già scaricato e valido: nessun nuovo download', () async {
    api.latest = latestJson('0.2.0');
    File('${downloads.path}${Platform.pathSeparator}WonderFlix-Setup-0.2.0.exe')
        .writeAsBytesSync(const [1, 2, 3]);
    final state = await checked(container());
    expect(state.ready, isTrue);
    expect(api.downloads, 0);
  });

  test('toglie gli installer delle versioni precedenti', () async {
    api.latest = latestJson('0.2.0');
    final old = File(
        '${downloads.path}${Platform.pathSeparator}WonderFlix-Setup-0.1.5.exe')
      ..writeAsBytesSync(const [0]);
    await checked(container());
    expect(old.existsSync(), isFalse);
  });

  test('toglie gli installer della versione installata anche senza release',
      () async {
    api.latest = null;
    String path(String name) => '${downloads.path}${Platform.pathSeparator}$name';
    final installedVersion = File(path('WonderFlix-Setup-0.1.0.exe'))
      ..writeAsBytesSync(const [0]);
    final older = File(path('WonderFlix-Setup-0.0.9.exe.part'))
      ..writeAsBytesSync(const [0]);
    final newer = File(path('WonderFlix-Setup-0.2.0.exe'))
      ..writeAsBytesSync(const [0]);
    final unknown = File(path('WonderFlix-Setup-nuovo.exe'))
      ..writeAsBytesSync(const [0]);
    await checked(container());
    expect(installedVersion.existsSync(), isFalse);
    expect(older.existsSync(), isFalse);
    expect(newer.existsSync(), isTrue);
    expect(unknown.existsSync(), isTrue);
  });

  test('sulla TV toglie anche gli APK delle versioni già installate', () async {
    api.latest = null;
    String path(String name) => '${downloads.path}${Platform.pathSeparator}$name';
    final oldApk = File(path('WonderFlix-TV-0.32.0.apk'))
      ..writeAsBytesSync(const [0]);
    final newerApk = File(path('WonderFlix-TV-0.34.0.apk.part'))
      ..writeAsBytesSync(const [0]);
    await checked(container(version: '0.33.0', tv: true));
    expect(oldApk.existsSync(), isFalse);
    expect(newerApk.existsSync(), isTrue);
  });

  test('sulla TV scarica e verifica l\'APK', () async {
    api.latest = latestJson('0.2.0', apk: true);
    final state = await checked(container(tv: true));
    expect(state.ready, isTrue);
    expect(state.installer!.path, endsWith('WonderFlix-TV-0.2.0.apk'));
    expect(state.installPermissionNeeded, isFalse);
  });

  test('sulla TV una release senza APK non è un aggiornamento, anche obbligatoria',
      () async {
    api.latest = latestJson('0.2.0',
        body: '<!-- wonderflix:min-version=0.2.0 -->');
    final state = await checked(container(tv: true));
    expect(api.latestCalls, 1);
    expect(api.downloads, 0);
    expect(state.release, isNull);
    expect(state.mandatory, isFalse);
  });

  test('sulla TV: permesso mancante, poi l\'installer parte', () async {
    api.latest = latestJson('0.2.0', apk: true);
    final c = container(tv: true);
    await checked(c);
    final controller = c.read(updateControllerProvider.notifier);
    outcomes = [InstallOutcome.needsPermission];
    await controller.install();
    var state = c.read(updateControllerProvider);
    expect(state.installPermissionNeeded, isTrue);
    expect(state.ready, isTrue);
    // Nessun nuovo controllo né download: si aspetta che l'utente riprema.
    expect(api.latestCalls, 1);

    await controller.install();
    state = c.read(updateControllerProvider);
    expect(installed, hasLength(2));
    expect(state.installPermissionNeeded, isFalse);
    expect(state.ready, isTrue);
  });

  test('permesso mancante: il controllo periodico non perde l\'avviso',
      () async {
    api.latest = latestJson('0.2.0', apk: true);
    final c = container(tv: true);
    await checked(c);
    outcomes = [InstallOutcome.needsPermission];
    await c.read(updateControllerProvider.notifier).install();
    await c.read(updateControllerProvider.notifier).check();
    expect(c.read(updateControllerProvider).installPermissionNeeded, isTrue);
  });

  test('cartella dei download assente: nessun errore', () async {
    downloads.deleteSync(recursive: true);
    api.latest = null;
    expect((await checked(container())).release, isNull);
  });

  test('obbligatorio con download fallito: "failed", poi riprova', () async {
    api.latest = latestJson('0.2.0',
        body: '<!-- wonderflix:min-version=0.2.0 -->');
    api.downloadError = const SocketException('offline');
    final c = container();
    final failed = await checked(c);
    expect(failed.mandatory, isTrue);
    expect(failed.failed, isTrue);
    expect(failed.ready, isFalse);

    api.downloadError = null;
    c.read(updateControllerProvider.notifier).retry();
    expect(c.read(updateControllerProvider).failed, isFalse);
    // Il nuovo tentativo scrive su disco: si aspetta che finisca.
    for (var i = 0; i < 100 && !c.read(updateControllerProvider).ready; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
    expect(c.read(updateControllerProvider).ready, isTrue);
  });

  /// Aspetta che [done] sia vero (il controllo scrive su disco).
  Future<void> waitFor(ProviderContainer c, bool Function(UpdateState) done) async {
    for (var i = 0; i < 100 && !done(c.read(updateControllerProvider)); i++) {
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
  }

  test('obbligatorio: un errore di rete al nuovo tentativo non sblocca l\'app',
      () async {
    api.latest = latestJson('0.2.0',
        body: '<!-- wonderflix:min-version=0.2.0 -->');
    api.downloadError = const SocketException('offline');
    final c = container();
    await checked(c);

    api.latestError = const SocketException('offline');
    c.read(updateControllerProvider.notifier).retry();
    await waitFor(c, (s) => s.failed || s.release == null);
    final state = c.read(updateControllerProvider);
    expect(state.mandatory, isTrue);
    expect(state.failed, isTrue);
    expect(state.release, isNotNull);
  });

  test('obbligatorio fallito e release sparita: "Riprova" torna allo stato vuoto',
      () async {
    api.latest = latestJson('0.2.0',
        body: '<!-- wonderflix:min-version=0.2.0 -->');
    api.downloadError = const SocketException('offline');
    final c = container();
    await checked(c);

    api.latest = null;
    c.read(updateControllerProvider.notifier).retry();
    await waitFor(c, (s) => s.release == null);
    final state = c.read(updateControllerProvider);
    expect(state.release, isNull);
    expect(state.mandatory, isFalse);
    expect(state.progress, isNull);
  });

  test('installer pronto: una nuova versione obbligatoria viene comunque vista',
      () async {
    api.latest = latestJson('0.2.0');
    final c = container();
    expect((await checked(c)).ready, isTrue);

    api.latest = latestJson('0.3.0',
        body: '<!-- wonderflix:min-version=0.3.0 -->');
    await c.read(updateControllerProvider.notifier).check();
    final state = c.read(updateControllerProvider);
    expect(state.release!.version, Version(0, 3, 0));
    expect(state.mandatory, isTrue);
    expect(state.ready, isTrue);
    expect(state.installer!.path, endsWith('WonderFlix-Setup-0.3.0.exe'));
  });

  test('installer pronto e stessa versione: nessun nuovo download', () async {
    api.latest = latestJson('0.2.0');
    final c = container();
    final first = await checked(c);
    await c.read(updateControllerProvider.notifier).check();
    final state = c.read(updateControllerProvider);
    expect(api.downloads, 1);
    expect(state.ready, isTrue);
    expect(state.installer!.path, first.installer!.path);
  });

  test('installer pronto ma cancellato: il controllo lo riscarica', () async {
    api.latest = latestJson('0.2.0');
    final c = container();
    final first = await checked(c);
    first.installer!.deleteSync();
    await c.read(updateControllerProvider.notifier).check();
    expect(api.downloads, 2);
    expect(c.read(updateControllerProvider).ready, isTrue);
    expect(first.installer!.existsSync(), isTrue);
  });

  test('installer pronto e errore di rete al controllo: resta pronto', () async {
    api.latest = latestJson('0.2.0',
        body: '<!-- wonderflix:min-version=0.2.0 -->');
    final c = container();
    final first = await checked(c);
    api.latestError = const SocketException('offline');
    await c.read(updateControllerProvider.notifier).check();
    final state = c.read(updateControllerProvider);
    expect(state.ready, isTrue);
    expect(state.mandatory, isTrue);
    expect(state.failed, isFalse);
    expect(state.installer!.path, first.installer!.path);
  });

  test('install con l\'installer cancellato: niente avvio, nuovo controllo',
      () async {
    api.latest = latestJson('0.2.0');
    final c = container();
    final first = await checked(c);
    first.installer!.deleteSync();
    await c.read(updateControllerProvider.notifier).install();
    expect(installed, isEmpty);
    await waitFor(c, (s) => s.ready);
    expect(api.latestCalls, 2);
    expect(c.read(updateControllerProvider).ready, isTrue);
  });

  test('install con il lanciatore che fallisce: nuovo controllo', () async {
    api.latest = latestJson('0.2.0',
        body: '<!-- wonderflix:min-version=0.2.0 -->');
    var launches = 0;
    final c = ProviderContainer.test(overrides: [
      hostPlatformProvider.overrideWithValue(HostPlatform.windows),
      appConfigProvider.overrideWithValue(testAppConfig),
      clientInfoProvider.overrideWithValue(const ClientInfo(
          client: 'WonderFlix', device: 'PC', deviceId: 'd', version: '0.1.0')),
      githubReleasesApiProvider.overrideWithValue(api),
      updateChecksEnabledProvider.overrideWithValue(true),
      updateDownloadDirectoryProvider.overrideWithValue(downloads),
      installUpdateProvider.overrideWithValue((file, sha256) async {
        launches++;
        throw const ProcessException('setup', [], 'accesso negato', 5);
      }),
    ]);
    await checked(c);
    await c.read(updateControllerProvider.notifier).install();
    expect(launches, 1);
    // Resta bloccato e riparte il controllo (trova l'installer già scaricato).
    await waitFor(c, (s) => s.ready);
    final state = c.read(updateControllerProvider);
    expect(api.latestCalls, 2);
    expect(state.mandatory, isTrue);
    expect(state.ready, isTrue);
  });

  test('facoltativo con errore di rete: nessun segno per l\'utente', () async {
    api.latestError = const SocketException('offline');
    final state = await checked(container());
    expect(state.release, isNull);
    expect(state.failed, isFalse);
  });

  test('install avvia l\'installer scaricato, con il suo SHA-256', () async {
    api.latest = latestJson('0.2.0');
    final c = container();
    final state = await checked(c);
    expect(state.installerSha256, fakeInstallerSha256);
    await c.read(updateControllerProvider.notifier).install();
    expect(installed.single.path, state.installer!.path);
    expect(installedSha256.single, fakeInstallerSha256);
  });

  test('installer pronto e stessa versione: l\'hash resta', () async {
    api.latest = latestJson('0.2.0');
    final c = container();
    await checked(c);
    await c.read(updateControllerProvider.notifier).check();
    expect(c.read(updateControllerProvider).installerSha256,
        fakeInstallerSha256);
  });

  test('doppio clic: l\'installer parte una volta sola', () async {
    api.latest = latestJson('0.2.0');
    final c = container();
    await checked(c);
    final controller = c.read(updateControllerProvider.notifier);
    final first = controller.install();
    final second = controller.install();
    await Future.wait([first, second]);
    expect(installed, hasLength(1));
  });

  test('controlli disattivati (build di sviluppo): nessuna chiamata', () async {
    final c = container(enabled: false);
    c.read(updateControllerProvider);
    await Future<void>.delayed(Duration.zero);
    expect(api.latestCalls, 0);
  });

  test('controllo all\'avvio e poi ogni 6 ore', () {
    fakeAsync((async) {
      final c = container();
      c.read(updateControllerProvider);
      async.flushMicrotasks();
      expect(api.latestCalls, 1);
      async.elapse(const Duration(hours: 6));
      expect(api.latestCalls, 2);
    });
  });

  group('Linux (AppImage)', () {
    final sep = Platform.pathSeparator;
    late Directory appDir;
    late String appImage;
    String inDownloads(String name) => '${downloads.path}$sep$name';

    setUp(() {
      appDir = Directory.systemTemp.createTempSync('wf_appimage_');
      // Il file in uso ha il nome della versione con cui è stato scaricato
      // la prima volta: dopo un aggiornamento resta quello.
      appImage = '${appDir.path}${sep}WonderFlix-0.1.0-x86_64.AppImage';
      File(appImage).writeAsBytesSync(const [7, 7, 7]);
    });

    tearDown(() {
      if (appDir.existsSync()) appDir.deleteSync(recursive: true);
    });

    ProviderContainer linux(
            {String version = '0.1.0',
            String? path,
            Future<InstallOutcome> Function(File, String?)? install}) =>
        container(
            version: version,
            platform: HostPlatform.linux,
            appImage: path ?? appImage,
            install: install);

    List<String> names(Directory directory) =>
        [for (final e in directory.listSync()) e.uri.pathSegments.last]..sort();

    test('scarica e verifica l\'AppImage nella cartella temporanea', () async {
      api.latest = latestJson('0.2.0', apk: true, appImage: true);
      final state = await checked(linux());
      expect(state.ready, isTrue);
      expect(state.manual, isFalse);
      expect(state.installer!.path,
          inDownloads('WonderFlix-0.2.0-x86_64.AppImage'));
      // Il controllo di scrivibilità non lascia file accanto all'AppImage.
      expect(names(appDir), ['WonderFlix-0.1.0-x86_64.AppImage']);
    });

    test('release senza AppImage (fino alla 0.42.x): nessun aggiornamento',
        () async {
      api.latest = latestJson('0.2.0',
          apk: true, body: '<!-- wonderflix:min-version=0.2.0 -->');
      final state = await checked(linux());
      expect(state.release, isNull);
      expect(state.mandatory, isFalse);
      expect(api.downloads, 0);
    });

    test('cartella dell\'AppImage non scrivibile: manuale, nessun download',
        () async {
      api.latest = latestJson('0.2.0', appImage: true);
      // Una cartella in cui non si può creare un file, su ogni sistema.
      final state = await checked(
          linux(path: '${appDir.path}${sep}manca${sep}WonderFlix.AppImage'));
      expect(state.release!.version, Version(0, 2, 0));
      expect(state.manual, isTrue);
      expect(state.ready, isFalse);
      expect(state.progress, isNull);
      expect(state.failed, isFalse);
      expect(api.downloads, 0);
      expect(downloads.listSync(), isEmpty);
    });

    test('non scrivibile e obbligatorio: manuale e bloccante', () async {
      api.latest = latestJson('0.2.0',
          appImage: true, body: '<!-- wonderflix:min-version=0.2.0 -->');
      final state = await checked(
          linux(path: '${appDir.path}${sep}manca${sep}WonderFlix.AppImage'));
      expect(state.manual, isTrue);
      expect(state.mandatory, isTrue);
      expect(api.downloads, 0);
    });

    test('la scrivibilità si ricontrolla a ogni controllo', () async {
      api.latest = latestJson('0.2.0', appImage: true);
      final later = Directory('${appDir.path}${sep}dopo');
      final c = linux(path: '${later.path}${sep}WonderFlix.AppImage');
      expect((await checked(c)).manual, isTrue);

      later.createSync();
      await c.read(updateControllerProvider.notifier).check();
      final state = c.read(updateControllerProvider);
      expect(state.manual, isFalse);
      expect(state.ready, isTrue);
      expect(api.downloads, 1);
      expect(later.listSync(), isEmpty);
    });

    test('pronto, poi cartella non più scrivibile: manuale', () async {
      api.latest = latestJson('0.2.0', appImage: true);
      final later = Directory('${appDir.path}${sep}dopo')..createSync();
      final c = linux(path: '${later.path}${sep}WonderFlix.AppImage');
      expect((await checked(c)).ready, isTrue);

      later.deleteSync();
      await c.read(updateControllerProvider.notifier).check();
      final state = c.read(updateControllerProvider);
      expect(state.manual, isTrue);
      expect(state.ready, isFalse);
    });

    test('la pulizia tocca solo la cartella temporanea, mai quella '
        'dell\'AppImage', () async {
      // Versione in uso 0.2.0, ma il file si chiama ancora 0.1.0.
      final olderInAppDir =
          File('${appDir.path}${sep}WonderFlix-0.0.9-x86_64.AppImage')
            ..writeAsBytesSync(const [8]);
      final installedVersion =
          File(inDownloads('WonderFlix-0.2.0-x86_64.AppImage'))
            ..writeAsBytesSync(const [0]);
      final olderPart =
          File(inDownloads('WonderFlix-0.1.0-x86_64.AppImage.part'))
            ..writeAsBytesSync(const [0]);
      final newer = File(inDownloads('WonderFlix-0.3.0-x86_64.AppImage'))
        ..writeAsBytesSync(const [0]);

      api.latest = null;
      final c = linux(version: '0.2.0');
      await checked(c);
      expect(installedVersion.existsSync(), isFalse);
      expect(olderPart.existsSync(), isFalse);
      expect(newer.existsSync(), isTrue);

      // Il download di una nuova versione toglie anche la 0.3.0.
      api.latest = latestJson('0.4.0', appImage: true);
      await c.read(updateControllerProvider.notifier).check();
      expect(c.read(updateControllerProvider).ready, isTrue);
      expect(newer.existsSync(), isFalse);

      expect(File(appImage).readAsBytesSync(), [7, 7, 7]);
      expect(olderInAppDir.existsSync(), isTrue);
      expect(names(appDir), [
        'WonderFlix-0.0.9-x86_64.AppImage',
        'WonderFlix-0.1.0-x86_64.AppImage',
      ]);
    });

    test('AppImage avviata dalla cartella temporanea: la pulizia la salta',
        () async {
      final inUse = File(inDownloads('WonderFlix-0.1.0-x86_64.AppImage'))
        ..writeAsBytesSync(const [7]);
      api.latest = null;
      final c = linux(version: '0.2.0', path: inUse.path);
      await checked(c);
      expect(inUse.existsSync(), isTrue);

      api.latest = latestJson('0.3.0', appImage: true);
      await c.read(updateControllerProvider.notifier).check();
      expect(c.read(updateControllerProvider).ready, isTrue);
      expect(inUse.readAsBytesSync(), [7]);
    });

    Future<InstallOutcome> failingInstall(File file, String? sha256) async {
      installed.add(file);
      throw const FileSystemException('rinomina non riuscita', '/a',
          OSError('Operation not permitted', 1));
    }

    test('installazione che fallisce: manuale per quella versione, senza '
        'riprovare in loop', () async {
      api.latest = latestJson('0.2.0',
          appImage: true, body: '<!-- wonderflix:min-version=0.2.0 -->');
      final c = linux(install: failingInstall);
      expect((await checked(c)).ready, isTrue);

      await c.read(updateControllerProvider.notifier).install();
      var state = c.read(updateControllerProvider);
      expect(installed, hasLength(1));
      expect(state.manual, isTrue);
      expect(state.mandatory, isTrue);
      expect(state.failed, isFalse);
      expect(state.ready, isFalse);
      expect(state.release!.version, Version(0, 2, 0));
      // Nessun nuovo controllo subito dopo.
      expect(api.latestCalls, 1);

      // Il controllo periodico resta sul manuale per la stessa versione.
      await c.read(updateControllerProvider.notifier).check();
      state = c.read(updateControllerProvider);
      expect(state.manual, isTrue);
      expect(state.mandatory, isTrue);
      expect(api.downloads, 1);

      // Una versione più nuova si riprova a installare da sola.
      api.latest = latestJson('0.3.0', appImage: true);
      await c.read(updateControllerProvider.notifier).check();
      state = c.read(updateControllerProvider);
      expect(state.manual, isFalse);
      expect(state.ready, isTrue);
      expect(state.release!.version, Version(0, 3, 0));
    });

    test('installazione facoltativa che fallisce: la barra apre la pagina',
        () async {
      api.latest = latestJson('0.2.0', appImage: true);
      final c = linux(install: failingInstall);
      await checked(c);
      await c.read(updateControllerProvider.notifier).install();
      final state = c.read(updateControllerProvider);
      expect(state.manual, isTrue);
      expect(state.mandatory, isFalse);
      expect(state.release!.version, Version(0, 2, 0));
    });

    test('install passa lo SHA-256 dell\'AppImage', () async {
      api.latest = latestJson('0.2.0', appImage: true);
      final c = linux();
      await checked(c);
      await c.read(updateControllerProvider.notifier).install();
      expect(installedSha256.single, fakeInstallerSha256);
    });

    test('"Apri la pagina della release" apre html_url', () async {
      api.latest = latestJson('0.2.0', appImage: true);
      final c = linux(path: '${appDir.path}${sep}manca${sep}WonderFlix.AppImage');
      await checked(c);
      await c.read(updateControllerProvider.notifier).openReleasePage();
      expect(opened.single.toString(),
          'https://github.com/owner/repo/releases/tag/v0.2.0');
    });
  });

  group('cartella dei download', () {
    String path(UpdateTarget target, Map<String, String> env,
            {String separator = '/'}) =>
        updateDownloadDirectoryPath(
            target: target,
            env: env,
            systemTemp: separator == '/' ? '/tmp' : r'C:\Temp',
            separator: separator);

    test('Linux: XDG_CACHE_HOME se assoluta, altrimenti ~/.cache', () {
      expect(
          path(UpdateTarget.linux,
              {'XDG_CACHE_HOME': '/c', 'HOME': '/home/u'}),
          '/c/wonderflix/updates');
      expect(path(UpdateTarget.linux, {'HOME': '/home/u'}),
          '/home/u/.cache/wonderflix/updates');
      // Relativa o vuota: le specifiche XDG dicono di ignorarla.
      expect(
          path(UpdateTarget.linux,
              {'XDG_CACHE_HOME': 'cache', 'HOME': '/home/u'}),
          '/home/u/.cache/wonderflix/updates');
      expect(
          path(UpdateTarget.linux, {'XDG_CACHE_HOME': '', 'HOME': '/home/u'}),
          '/home/u/.cache/wonderflix/updates');
    });

    test('Linux senza HOME: la cartella temporanea', () {
      expect(path(UpdateTarget.linux, const {}), '/tmp/WonderFlix');
    });

    test('Windows e TV: la cartella temporanea, come prima', () {
      expect(
          path(UpdateTarget.windows, {'XDG_CACHE_HOME': '/c'},
              separator: r'\'),
          r'C:\Temp\WonderFlix');
      expect(path(UpdateTarget.tv, {'HOME': '/data'}), '/tmp/WonderFlix');
    });
  });

  test('bersaglio dell\'aggiornamento dal sistema', () {
    UpdateTarget target(HostPlatform platform, {bool tv = false}) =>
        ProviderContainer.test(overrides: [
          hostPlatformProvider.overrideWithValue(platform),
          androidTvProvider.overrideWithValue(tv),
        ]).read(updateTargetProvider);
    expect(target(HostPlatform.windows), UpdateTarget.windows);
    expect(target(HostPlatform.linux), UpdateTarget.linux);
    expect(target(HostPlatform.androidTv, tv: true), UpdateTarget.tv);
  });

  test('controlli: su Linux senza APPIMAGE mai, anche in release', () {
    bool enabled(HostPlatform platform,
            {String? appImage, bool release = true}) =>
        ProviderContainer.test(overrides: [
          hostPlatformProvider.overrideWithValue(platform),
          androidTvProvider.overrideWithValue(false),
          appImagePathProvider.overrideWithValue(appImage),
          updateChecksRequestedProvider.overrideWithValue(release),
        ]).read(updateChecksEnabledProvider);
    expect(enabled(HostPlatform.linux), isFalse);
    expect(enabled(HostPlatform.linux, appImage: '/a/WonderFlix.AppImage'),
        isTrue);
    expect(
        enabled(HostPlatform.linux,
            appImage: '/a/WonderFlix.AppImage', release: false),
        isFalse);
    expect(enabled(HostPlatform.windows), isTrue);
    expect(enabled(HostPlatform.windows, release: false), isFalse);
  });

  group('Android mobile', () {
    String inDownloads(String name) =>
        '${downloads.path}${Platform.pathSeparator}$name';

    test('updateTargetProvider mappa HostPlatform.android a UpdateTarget.android',
        () {
      final target = ProviderContainer.test(overrides: [
        hostPlatformProvider.overrideWithValue(HostPlatform.android),
        androidTvProvider.overrideWithValue(false),
      ]).read(updateTargetProvider);
      expect(target, UpdateTarget.android);
    });

    test('scarica e verifica l\'APK di Android mobile', () async {
      api.latest = latestJson('0.2.0', androidApk: true);
      final state = await checked(container(platform: HostPlatform.android));
      expect(state.ready, isTrue);
      expect(state.installer!.path, endsWith('WonderFlix-Android-0.2.0.apk'));
      expect(state.installPermissionNeeded, isFalse);
    });

    test('una release con solo APK TV viene ignorata, anche obbligatoria',
        () async {
      api.latest = latestJson('0.2.0',
          apk: true, body: '<!-- wonderflix:min-version=0.2.0 -->');
      final state = await checked(container(platform: HostPlatform.android));
      expect(api.latestCalls, 1);
      expect(api.downloads, 0);
      expect(state.release, isNull);
      expect(state.mandatory, isFalse);
    });

    test('pulisce gli APK Android precedenti e conserva quelli più nuovi',
        () async {
      api.latest = null;
      final oldApk = File(inDownloads('WonderFlix-Android-0.32.0.apk'))
        ..writeAsBytesSync(const [0]);
      final newerPart = File(inDownloads('WonderFlix-Android-0.34.0.apk.part'))
        ..writeAsBytesSync(const [0]);
      await checked(container(version: '0.33.0', platform: HostPlatform.android));
      expect(oldApk.existsSync(), isFalse);
      expect(newerPart.existsSync(), isTrue);

      final previousApk = File(inDownloads('WonderFlix-Android-0.1.5.apk'))
        ..writeAsBytesSync(const [0]);
      api.latest = latestJson('0.2.0', androidApk: true);
      await checked(container(version: '0.1.0', platform: HostPlatform.android));
      expect(previousApk.existsSync(), isFalse);
    });

    test('installUpdateProvider invoca installApk sul canale wonderflix/device',
        () async {
      TestWidgetsFlutterBinding.ensureInitialized();
      const channel = MethodChannel('wonderflix/device');
      final calls = <MethodCall>[];
      var nextResult = 'needsPermission';
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
        calls.add(call);
        return nextResult;
      });
      addTearDown(() => TestDefaultBinaryMessengerBinding
          .instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null));

      final c = ProviderContainer.test(overrides: [
        hostPlatformProvider.overrideWithValue(HostPlatform.android),
        androidTvProvider.overrideWithValue(false),
      ]);
      final installer = File(inDownloads('WonderFlix-Android-0.2.0.apk'));
      final install = c.read(installUpdateProvider);

      expect(await install(installer, fakeInstallerSha256),
          InstallOutcome.needsPermission);
      nextResult = 'started';
      expect(await install(installer, fakeInstallerSha256),
          InstallOutcome.started);

      expect(calls, hasLength(2));
      for (final call in calls) {
        expect(call.method, 'installApk');
        expect(call.arguments, {'path': installer.path});
      }
    });

    test('updateDownloadDirectoryPath su Android usa la cartella temporanea',
        () {
      expect(
          updateDownloadDirectoryPath(
              target: UpdateTarget.android,
              env: const {'HOME': '/data'},
              systemTemp: '/tmp',
              separator: '/'),
          '/tmp/WonderFlix');
    });
  });
}
