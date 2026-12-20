import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:logging/logging.dart';
import 'package:pub_semver/pub_semver.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../app/providers.dart';
import '../../core/platform/host_platform.dart';
import '../../core/platform/platform_info.dart';
import '../../core/platform/tv_provider.dart';
import '../../core/system/running_appimage.dart';
import 'appimage_installer.dart';
import 'github_releases_api.dart';
import 'release_info.dart';

final _log = Logger('update');

/// Stato dell'aggiornamento.
class UpdateState {
  const UpdateState({
    this.release,
    this.mandatory = false,
    this.progress,
    this.installer,
    this.installerSha256,
    this.failed = false,
    this.installPermissionNeeded = false,
    this.manual = false,
  });

  /// Versione più nuova trovata; `null` = nessun aggiornamento.
  final ReleaseInfo? release;

  /// La versione installata è sotto `min-version`: l'app va bloccata.
  final bool mandatory;

  /// Download in corso, da 0 a 1.
  final double? progress;

  /// Installer scaricato e verificato.
  final File? installer;

  /// SHA-256 atteso di [installer], dal file `.sha256` della release: su
  /// Linux la copia accanto all'AppImage si verifica di nuovo.
  final String? installerSha256;

  /// Download non riuscito (lo si mostra solo se obbligatorio).
  final bool failed;

  /// Sulla TV: Android non permette ancora a WonderFlix di installare app;
  /// le impostazioni si sono aperte, poi si preme di nuovo "Aggiorna".
  final bool installPermissionNeeded;

  /// Su Linux: la cartella dell'AppImage non è scrivibile (es. `/opt`), o
  /// la sostituzione del file non è riuscita; si aggiorna dalla pagina della
  /// release.
  final bool manual;

  bool get ready => installer != null;
}

/// Esito dell'avvio dell'installer (sulla TV; Windows chiude l'app).
enum InstallOutcome { started, needsPermission }

final githubReleasesApiProvider = Provider<GitHubReleasesApi>((ref) {
  final api = GitHubReleasesApi(
      userAgent: 'WonderFlix/${ref.watch(clientInfoProvider).version}');
  ref.onDispose(api.close);
  return api;
});

/// Cosa si aggiorna: dal sistema dell'app. La TV si riconosce da
/// [androidTvProvider], come nel resto del controller.
final updateTargetProvider = Provider<UpdateTarget>((ref) {
  if (ref.watch(androidTvProvider)) return UpdateTarget.tv;
  return switch (ref.watch(hostPlatformProvider)) {
    HostPlatform.linux => UpdateTarget.linux,
    HostPlatform.android => UpdateTarget.android,
    HostPlatform.androidTv => UpdateTarget.tv,
    HostPlatform.windows || HostPlatform.web => UpdateTarget.windows,
  };
});

/// Il percorso della nostra AppImage, se l'app gira da lì
/// ([runningAppImagePathFrom]). Solo su Linux; altrove `null`.
final appImagePathProvider = Provider<String?>((ref) =>
    ref.watch(hostPlatformProvider) == HostPlatform.linux
        ? runningAppImagePath()
        : null);

/// Build release, o una di sviluppo con
/// `--dart-define=wfForceUpdateCheck=true` per provare gli aggiornamenti.
final updateChecksRequestedProvider = Provider<bool>((ref) =>
    kReleaseMode || const bool.fromEnvironment('wfForceUpdateCheck'));

/// Solo nelle build release: in sviluppo l'app proporrebbe di installare
/// sopra se stessa. Su Linux solo dentro un'AppImage, anche con
/// `wfForceUpdateCheck`: senza `APPIMAGE` (`flutter run`, build estratta) non
/// c'è un file da sostituire (spec §7.2).
final updateChecksEnabledProvider = Provider<bool>((ref) {
  if (!ref.watch(updateChecksRequestedProvider)) return false;
  return ref.watch(updateTargetProvider) != UpdateTarget.linux ||
      ref.watch(appImagePathProvider) != null;
});

/// Apre un indirizzo nel browser.
final openUrlProvider = Provider<Future<bool> Function(Uri url)>(
    (ref) => (url) => launchUrl(url, mode: LaunchMode.externalApplication));

/// La cartella dei download: `%TEMP%\WonderFlix` su Windows,
/// `code_cache/WonderFlix` su Android ([systemTemp] è `getCodeCacheDir()`: lo
/// condivide il FileProvider, `res/xml/update_paths.xml`). Su Linux non la
/// `/tmp` condivisa con gli altri utenti, ma la cache dell'utente:
/// `$XDG_CACHE_HOME/wonderflix/updates` se è un percorso assoluto (le
/// specifiche XDG ignorano quelli relativi), altrimenti
/// `$HOME/.cache/wonderflix/updates`; senza `HOME`, come su Windows.
String updateDownloadDirectoryPath({
  required UpdateTarget target,
  required Map<String, String> env,
  required String systemTemp,
  required String separator,
}) {
  if (target == UpdateTarget.linux) {
    final cache = env['XDG_CACHE_HOME'];
    if (cache != null && cache.startsWith('/')) {
      return '$cache/wonderflix/updates';
    }
    final home = env['HOME'];
    if (home != null && home.isNotEmpty) {
      return '$home/.cache/wonderflix/updates';
    }
  }
  return '$systemTemp${separator}WonderFlix';
}

final updateDownloadDirectoryProvider = Provider<Directory>((ref) => Directory(
    updateDownloadDirectoryPath(
        target: ref.watch(updateTargetProvider),
        env: environment(),
        systemTemp: Directory.systemTemp.path,
        separator: Platform.pathSeparator)));

/// Windows: avvia l'installer in silenzio e chiude l'app. L'installer aspetta
/// che l'app sia chiusa (mutex) e la riapre al termine. TV: passa l'APK
/// all'installer di Android (`MainActivity.installApk`); l'app resta aperta.
/// Linux: sostituisce l'AppImage, avvia la nuova e chiude l'app (spec §7.2);
/// la copia si verifica con [sha256], l'hash atteso dell'installer.
final installUpdateProvider =
    Provider<Future<InstallOutcome> Function(File installer, String? sha256)>(
        (ref) {
  final target = ref.watch(updateTargetProvider);
  if (target == UpdateTarget.linux) {
    final appImage = ref.watch(appImagePathProvider);
    return (installer, sha256) async {
      if (appImage == null) throw StateError('APPIMAGE non impostato');
      if (sha256 == null) throw StateError('SHA-256 atteso mancante');
      _log.info('sostituzione dell\'AppImage e riavvio');
      await replaceAppImage(
        downloaded: installer,
        expectedSha256: sha256,
        appImagePath: appImage,
        pid: pid,
        start: (executable, arguments) => Process.start(executable, arguments,
            mode: ProcessStartMode.detached),
      );
      exit(0);
    };
  }
  if (target == UpdateTarget.tv || target == UpdateTarget.android) {
    return (installer, _) async {
      _log.info('avvio dell\'installer di Android');
      final outcome = await const MethodChannel('wonderflix/device')
          .invokeMethod<String>('installApk', {'path': installer.path});
      return outcome == 'needsPermission'
          ? InstallOutcome.needsPermission
          : InstallOutcome.started;
    };
  }
  return (installer, _) async {
    _log.info('avvio dell\'installer e chiusura dell\'app');
    await Process.start(installer.path,
        const ['/VERYSILENT', '/SUPPRESSMSGBOXES', '/NORESTART'],
        mode: ProcessStartMode.detached);
    exit(0);
  };
});

final _repoPattern = RegExp(r'^[\w.-]+/[\w.-]+$');

/// Controlla gli aggiornamenti all'avvio e ogni [checkInterval]; scarica e
/// verifica l'installer in background. Gli errori finiscono solo nel log e
/// si riprova al controllo successivo.
class UpdateController extends Notifier<UpdateState> {
  static const checkInterval = Duration(hours: 6);

  bool _checking = false;
  bool _installing = false;

  /// Su Linux: versione la cui installazione non è riuscita (es. rinomina
  /// negata). Resta manuale fino a una versione più nuova: riprovare darebbe
  /// lo stesso errore, e un aggiornamento obbligatorio non avrebbe uscita.
  Version? _installFailedVersion;

  @override
  UpdateState build() {
    if (!ref.watch(updateChecksEnabledProvider)) return const UpdateState();
    final timer = Timer.periodic(checkInterval, (_) => unawaited(check()));
    ref.onDispose(timer.cancel);
    scheduleMicrotask(() => unawaited(check()));
    return const UpdateState();
  }

  void _set(UpdateState next) {
    if (ref.mounted) state = next;
  }

  Future<void> check() async {
    if (_checking || !ref.mounted) return;
    _checking = true;
    var mandatory = false;
    try {
      final current = Version.parse(ref.read(clientInfoProvider).version);
      _deleteInstalledInstallers(current);
      final target = ref.read(updateTargetProvider);
      final repo = ref.read(appConfigProvider).githubRepo;
      if (!_repoPattern.hasMatch(repo)) return;
      final api = ref.read(githubReleasesApiProvider);
      final json = await api.latestRelease(repo);
      final release = json == null
          ? null
          : parseRelease(json, target: target);
      // Nessun aggiornamento: si azzera lo stato (anche quello di "Riprova").
      if (release == null) {
        _log.info('nessuna release utilizzabile su $repo');
        _set(const UpdateState());
        return;
      }
      if (release.version <= current) {
        _set(const UpdateState());
        return;
      }
      final minVersion = release.minVersion;
      mandatory = minVersion != null && current < minVersion;
      // Su Linux si sostituisce il file dell'AppImage: se la sua cartella non
      // è scrivibile, o la sostituzione di questa versione non è già
      // riuscita, si aggiorna a mano. Si ricontrolla a ogni giro.
      if (target == UpdateTarget.linux) {
        final String? reason;
        if (release.version == _installFailedVersion) {
          reason = 'installazione non riuscita';
        } else if (!_canReplaceAppImage()) {
          reason = 'cartella dell\'AppImage non scrivibile';
        } else {
          reason = null;
        }
        if (reason != null) {
          _log.info('$reason: ${release.version} dalla pagina della release');
          _set(UpdateState(
              release: release, mandatory: mandatory, manual: true));
          return;
        }
      }
      // Installer di questa versione già pronto e ancora su disco: aggiorna
      // solo `mandatory` (può cambiare) senza riscaricare.
      final ready = state.installer;
      if (ready != null &&
          state.release?.version == release.version &&
          await ready.exists()) {
        _set(UpdateState(
            release: release,
            mandatory: mandatory,
            installer: ready,
            installerSha256: state.installerSha256,
            installPermissionNeeded: state.installPermissionNeeded));
        return;
      }
      _set(UpdateState(release: release, mandatory: mandatory, progress: 0));
      final (installer, sha256) = await _download(api, release, mandatory);
      _set(UpdateState(
          release: release,
          mandatory: mandatory,
          installer: installer,
          installerSha256: sha256));
      _log.info('aggiornamento ${release.version} pronto'
          '${mandatory ? ' (obbligatorio)' : ''}');
    } on Object catch (error) {
      _log.warning('aggiornamento non riuscito: $error');
      // Errore prima di un nuovo download: l'installer pronto resta valido,
      // e la pagina della release si apre anche senza download.
      if (state.ready || state.manual) return;
      // Un errore temporaneo non sblocca un aggiornamento già obbligatorio.
      final release = state.release;
      final keep = (mandatory || state.mandatory) && release != null;
      _set(keep
          ? UpdateState(release: release, mandatory: true, failed: true)
          : const UpdateState());
    } finally {
      _checking = false;
    }
  }

  /// Nuovo tentativo dopo un download fallito (schermata bloccante).
  void retry() {
    final release = state.release;
    if (release == null) return;
    _set(UpdateState(release: release, mandatory: state.mandatory, progress: 0));
    unawaited(check());
  }

  /// Caso [UpdateState.manual]: la pagina della release nel browser.
  Future<void> openReleasePage() async {
    final release = state.release;
    if (release == null) return;
    final repo = ref.read(appConfigProvider).githubRepo;
    final url = release.releasePageUrl ??
        Uri.https('github.com', '/$repo/releases/latest');
    try {
      if (!await ref.read(openUrlProvider)(url)) {
        _log.warning('pagina della release non aperta');
      }
    } on Object catch (error) {
      _log.warning('pagina della release non aperta (${error.runtimeType})');
    }
  }

  Future<void> install() async {
    final installer = state.installer;
    // Doppio clic su "Riavvia ora": la seconda chiamata non fa nulla.
    if (installer == null || _installing) return;
    _installing = true;
    try {
      if (await installer.exists()) {
        final outcome = await ref.read(installUpdateProvider)(
            installer, state.installerSha256);
        // TV: l'installer di sistema sostituisce l'app; se l'utente annulla
        // (o la firma non va) l'app resta usabile e "Aggiorna" si ripreme.
        _set(UpdateState(
            release: state.release,
            mandatory: state.mandatory,
            installer: installer,
            installerSha256: state.installerSha256,
            installPermissionNeeded:
                outcome == InstallOutcome.needsPermission));
        return;
      }
      _log.warning('installer non più presente: si riscarica');
    } on Object catch (error) {
      // Niente `$error`: conterrebbe il percorso (con il nome utente).
      _log.warning('avvio dell\'installer non riuscito (${error.runtimeType})');
      // Linux: rinomina negata (EPERM, EBUSY...) o copia non valida. Riprovare
      // darebbe lo stesso errore: per questa versione si passa alla pagina
      // della release, anche nella schermata bloccante.
      final release = state.release;
      if (ref.read(updateTargetProvider) == UpdateTarget.linux &&
          release != null) {
        _installFailedVersion = release.version;
        _set(UpdateState(
            release: release, mandatory: state.mandatory, manual: true));
        return;
      }
    } finally {
      _installing = false;
    }
    // Si torna allo stato del download e si riparte dal controllo.
    final release = state.release;
    _set(state.mandatory && release != null
        ? UpdateState(release: release, mandatory: true, failed: true)
        : const UpdateState());
    unawaited(check());
  }

  /// L'installer scaricato e verificato, con il suo SHA-256.
  Future<(File, String)> _download(
      GitHubReleasesApi api, ReleaseInfo release, bool mandatory) async {
    final expected = parseSha256File(await api.downloadText(release.checksumUrl));
    if (expected == null) throw const FormatException('file .sha256 non valido');
    final directory = ref.read(updateDownloadDirectoryProvider);
    await directory.create(recursive: true);
    final target = File(
        '${directory.path}${Platform.pathSeparator}${release.installerName}');
    await _deleteOtherInstallers(directory, target);
    if (await target.exists() && await sha256OfFile(target) == expected) {
      return (target, expected);
    }
    final partial = File('${target.path}.part');
    await api.downloadFile(release.installerUrl, partial,
        onProgress: (progress) => _set(UpdateState(
            release: release, mandatory: mandatory, progress: progress)));
    if (await sha256OfFile(partial) != expected) {
      await partial.delete();
      throw StateError('SHA-256 dell\'installer ${release.version} non valido');
    }
    if (await target.exists()) await target.delete();
    return (await partial.rename(target.path), expected);
  }

  static final _installerFile = RegExp(
      r'^WonderFlix-(?:Setup-(.+)\.exe|(?:TV|Android)-(.+)\.apk|(.+)-x86_64\.AppImage)'
      r'(\.part)?$');

  bool _canReplaceAppImage() {
    final appImage = ref.read(appImagePathProvider);
    return appImage != null && canCreateFilesIn(File(appImage).parent, pid: pid);
  }

  /// [file] è l'AppImage in uso. Le pulizie toccano solo la cartella dei
  /// download, ma se l'utente l'ha avviata proprio da lì non va cancellata.
  bool _isRunningAppImage(File file) {
    final appImage = ref.read(appImagePathProvider);
    if (appImage == null) return false;
    if (file.path == appImage) return true;
    try {
      return FileSystemEntity.identicalSync(file.path, appImage);
    } on FileSystemException {
      return false;
    }
  }

  /// Installer (anche parziali) di versioni già installate o precedenti:
  /// l'aggiornamento è riuscito, non servono più. Sincrona: la cartella
  /// contiene al massimo pochi file. Solo la cartella dei download, mai
  /// quella dell'AppImage: lì c'è il file in uso, col nome di una versione
  /// più vecchia.
  void _deleteInstalledInstallers(Version current) {
    final directory = ref.read(updateDownloadDirectoryProvider);
    try {
      if (!directory.existsSync()) return;
      for (final entity in directory.listSync()) {
        if (entity is! File) continue;
        final match =
            _installerFile.firstMatch(entity.uri.pathSegments.last);
        if (match == null) continue;
        final Version version;
        try {
          version = Version.parse(match[1] ?? match[2] ?? match[3]!);
        } on FormatException {
          continue;
        }
        if (version > current || _isRunningAppImage(entity)) continue;
        try {
          entity.deleteSync();
        } on FileSystemException {
          // In uso o già eliminato: non importa.
        }
      }
    } on FileSystemException {
      // Cartella non leggibile: si riprova al prossimo controllo.
    }
  }

  /// Installer di versioni precedenti rimasti nella cartella dei download
  /// (`%TEMP%\WonderFlix`, su Linux `~/.cache/wonderflix/updates`).
  Future<void> _deleteOtherInstallers(Directory directory, File keep) async {
    await for (final entity in directory.list()) {
      final name = entity.uri.pathSegments.last;
      if (entity is File &&
          (name.startsWith('WonderFlix-Setup-') ||
              name.startsWith('WonderFlix-TV-') ||
              name.startsWith('WonderFlix-Android-') ||
              _installerFile.firstMatch(name)?[3] != null) &&
          entity.path != keep.path &&
          !_isRunningAppImage(entity)) {
        try {
          await entity.delete();
        } on FileSystemException {
          // In uso o già eliminato: non importa.
        }
      }
    }
  }
}

final updateControllerProvider =
    NotifierProvider<UpdateController, UpdateState>(UpdateController.new);
