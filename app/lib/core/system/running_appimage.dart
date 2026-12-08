import 'dart:io';

import 'package:logging/logging.dart';

import 'desktop_entry.dart';

final _log = Logger('appimage');

/// Il percorso della nostra AppImage se il processo gira da lì, altrimenti
/// `null` (sviluppo, `flutter run`, build estratta).
///
/// Il runtime di ogni AppImage mette `APPIMAGE` (il file) e `APPDIR` (la
/// cartella montata) nell'ambiente, e i processi figli li ereditano: avviata
/// da un terminale dentro un'altra AppImage (es. un IDE), WonderFlix vedrebbe
/// le variabili di quella. Quindi `APPIMAGE` vale solo se anche `APPDIR` c'è,
/// se [executable] (`Platform.resolvedExecutable`, già risolto) sta dentro
/// `APPDIR` risolto con [resolve] (di default com'è), e se in `APPDIR` c'è il
/// nostro file `.desktop`, che `linux/packaging/build_appimage.sh` mette
/// nella radice. Se [resolve] lancia (cartella sparita), `null`.
String? runningAppImagePathFrom(
  Map<String, String> env, {
  required String executable,
  required bool Function(String path) fileExists,
  String Function(String path)? resolve,
}) {
  final appImage = env['APPIMAGE'];
  final appDir = env['APPDIR'];
  if (appImage == null || appImage.isEmpty) return null;
  if (appDir == null || appDir.isEmpty) return null;
  final String root;
  try {
    root = (resolve ?? _same)(appDir).replaceFirst(RegExp(r'/+$'), '');
  } on Exception {
    return null;
  }
  if (root.isEmpty || !executable.startsWith('$root/')) return null;
  if (!fileExists('$root/$desktopAppId.desktop')) return null;
  return appImage;
}

String _same(String path) => path;

/// [runningAppImagePathFrom] per questo processo, calcolato una volta sola
/// (l'ambiente non cambia). Solo su Linux.
String? runningAppImagePath() => _runningAppImagePath;

final String? _runningAppImagePath = _detectRunningAppImage();

String? _detectRunningAppImage() {
  final env = Platform.environment;
  final path = runningAppImagePathFrom(
    env,
    executable: Platform.resolvedExecutable,
    fileExists: (path) => File(path).existsSync(),
    resolve: (path) => Directory(path).resolveSymbolicLinksSync(),
  );
  if (path == null && (env['APPIMAGE'] ?? '').isNotEmpty) {
    _log.info('APPIMAGE ignorata: è di un altro programma (ambiente '
        'ereditato), WonderFlix non gira da un\'AppImage');
  }
  return path;
}
