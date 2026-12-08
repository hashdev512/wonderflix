import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:logging/logging.dart';

final _log = Logger('desktop_entry');

/// L'ID dell'app (spec §4): nome del file `.desktop`, dell'icona e
/// `app_id` della finestra su Wayland, che il desktop usa per abbinarli.
const desktopAppId = 'it.wonderflix.WonderFlix';

/// Aggiorna la cache del menu per la cartella `applications/` data.
typedef DesktopDatabaseRefresher = Future<void> Function(String directory);

/// Il file `.desktop` che mette nel menu l'AppImage in [appImagePath] (spec
/// §8.3). Lancia [ArgumentError] se il percorso ha caratteri di controllo
/// diversi da tab, a capo e ritorno a capo: nel file non si possono scrivere.
String desktopEntryContent({required String appImagePath}) {
  if (appImagePath.contains(RegExp(r'[\x00-\x08\x0b\x0c\x0e-\x1f\x7f]'))) {
    throw ArgumentError.value(
        appImagePath, 'appImagePath', 'caratteri di controllo nel percorso');
  }
  return [
    '[Desktop Entry]',
    'Type=Application',
    'Name=WonderFlix',
    'Exec=${_escapeString('${_quoteArgument(appImagePath)} %U')}',
    'Icon=$desktopAppId',
    'StartupWMClass=$desktopAppId',
    'Categories=AudioVideo;Video;Player;',
    'Terminal=false',
    '',
  ].join('\n');
}

/// Argomento di `Exec` tra virgolette: dentro, `"`, `` ` ``, `$` e `\` vogliono
/// una `\` davanti; `%` si scrive `%%`, se no sarebbe un codice di campo
/// (spec Desktop Entry, "The Exec key").
String _quoteArgument(String value) {
  final escaped = value
      .replaceAllMapped(RegExp(r'["`$\\]'), (m) => '\\${m[0]}')
      .replaceAll('%', '%%');
  return '"$escaped"';
}

/// Escape dei valori di tipo stringa, applicato a tutto il valore dopo
/// quello delle virgolette: `\` diventa `\\`, e i caratteri di controllo non
/// spezzano la riga.
String _escapeString(String value) => value
    .replaceAll(r'\', r'\\')
    .replaceAll('\n', r'\n')
    .replaceAll('\t', r'\t')
    .replaceAll('\r', r'\r');

/// `XDG_DATA_HOME` se è un percorso assoluto, altrimenti `$HOME/.local/share`
/// (XDG Base Directory). `null` se non c'è nemmeno `HOME`.
String? dataHomeFrom(Map<String, String> env) {
  final xdg = env['XDG_DATA_HOME'];
  if (xdg != null && xdg.isNotEmpty && Directory(xdg).isAbsolute) return xdg;
  final home = env['HOME'];
  if (home == null || home.isEmpty) return null;
  final sep = Platform.pathSeparator;
  return '$home$sep.local${sep}share';
}

/// Le cartelle e i file da scrivere sotto [dataHome].
class _Paths {
  _Paths(String dataHome)
      : applications = '$dataHome${_sep}applications',
        icon = '$dataHome${_sep}icons${_sep}hicolor${_sep}256x256$_sep'
            'apps$_sep$desktopAppId.png';

  static final _sep = Platform.pathSeparator;

  final String applications;
  final String icon;

  String get desktop => '$applications$_sep$desktopAppId.desktop';
}

_Paths _pathsFrom(Map<String, String> env) {
  final dataHome = dataHomeFrom(env);
  if (dataHome == null) {
    throw StateError('né XDG_DATA_HOME né HOME: nessuna cartella dei dati');
  }
  return _Paths(dataHome);
}

/// Mette WonderFlix nel menu del desktop: il file `.desktop` per l'AppImage
/// in [appImagePath] e l'icona ([iconBytes], PNG 256×256), ciascuno scritto
/// solo se manca o è diverso (spec §8.3). Se l'AppImage è stata spostata,
/// cambia la riga `Exec`. Dopo un `.desktop` nuovo si aggiorna la cache del
/// menu; se non riesce, solo un log.
Future<void> installDesktopEntry({
  required String appImagePath,
  required Map<String, String> env,
  required Future<List<int>> Function() iconBytes,
  @visibleForTesting DesktopDatabaseRefresher? refreshDatabase,
}) async {
  final paths = _pathsFrom(env);
  final content = desktopEntryContent(appImagePath: appImagePath);
  final icon = File(paths.icon);
  final bytes = await iconBytes();
  // L'icona prima: il menu che vede il nuovo `.desktop` la trova già.
  if (!await _sameBytes(icon, bytes)) {
    await _writeAtomically(icon, bytes);
    _log.info('icona del menu scritta in ${icon.path}');
  }
  final desktop = File(paths.desktop);
  // Un integratore (l'installer di AppImage di CachyOS, AppImageLauncher,
  // Gear Lever…) ha già messo questa AppImage nel menu: una seconda voce
  // sarebbe un doppione. La nostra, se c'è da prima, si toglie.
  final other = await _otherEntryFor(paths, appImagePath);
  if (other != null) {
    _log.info('voce del menu già presente ($other): la nostra non serve');
    if (await desktop.exists()) {
      await desktop.delete();
      await _refresh(refreshDatabase, paths.applications);
    }
    return;
  }
  if (!await _sameText(desktop, content)) {
    await _writeAtomically(desktop, utf8.encode(content));
    _log.info('voce del menu scritta in ${desktop.path}');
    await _refresh(refreshDatabase, paths.applications);
  }
}

/// `true` se il file `.desktop` [content] apre l'AppImage in [appImagePath]:
/// col primo argomento di una riga `Exec`, o con una chiave `X-…` che vale
/// proprio quel percorso (es. `X-CachyOS-PI-AppImage`). Una voce nascosta
/// (`Hidden` o `NoDisplay`) non conta: nel menu non si vede.
bool desktopEntryOpens(String content, String appImagePath) {
  var opens = false;
  for (final raw in const LineSplitter().convert(content)) {
    final line = raw.trim();
    final equals = line.indexOf('=');
    if (equals <= 0) continue;
    final key = line.substring(0, equals).trim();
    final value = line.substring(equals + 1).trim();
    if ((key == 'Hidden' || key == 'NoDisplay') && value == 'true') {
      return false;
    }
    if (key == 'Exec' && _execProgram(value) == appImagePath) opens = true;
    if (key.startsWith('X-') && _unescapeString(value) == appImagePath) {
      opens = true;
    }
  }
  return opens;
}

/// Il programma di una riga `Exec`: il primo argomento, senza virgolette né
/// escape (il contrario di [_quoteArgument] e [_escapeString]).
String _execProgram(String value) {
  final exec = _unescapeString(value);
  if (!exec.startsWith('"')) {
    final space = exec.indexOf(' ');
    return space < 0 ? exec : exec.substring(0, space);
  }
  final out = StringBuffer();
  for (var i = 1; i < exec.length; i++) {
    final c = exec[i];
    if (c == '\\' && i + 1 < exec.length) {
      out.write(exec[++i]);
    } else if (c == '"') {
      break;
    } else {
      out.write(c);
    }
  }
  return out.toString().replaceAll('%%', '%');
}

String _unescapeString(String value) => value.replaceAllMapped(
    RegExp(r'\\([\\ntsr])'),
    (m) => switch (m[1]) {
          'n' => '\n',
          't' => '\t',
          'r' => '\r',
          's' => ' ',
          _ => m[1]!,
        });

/// Il nome di un altro `.desktop` in `applications/` che apre già
/// [appImagePath], o `null`.
Future<String?> _otherEntryFor(_Paths paths, String appImagePath) async {
  final dir = Directory(paths.applications);
  if (!await dir.exists()) return null;
  await for (final entity in dir.list()) {
    if (entity is! File ||
        !entity.path.endsWith('.desktop') ||
        entity.path == paths.desktop) {
      continue;
    }
    try {
      if (desktopEntryOpens(await entity.readAsString(), appImagePath)) {
        return entity.uri.pathSegments.last;
      }
    } on FileSystemException {
      // Illeggibile o non UTF-8: non è una voce che ci riguarda.
    }
  }
  return null;
}

/// Toglie WonderFlix dal menu: cancella il file `.desktop` e l'icona, anche
/// se uno dei due manca già. Al prossimo avvio dell'AppImage tornano.
Future<void> removeDesktopEntry({
  required Map<String, String> env,
  @visibleForTesting DesktopDatabaseRefresher? refreshDatabase,
}) async {
  final paths = _pathsFrom(env);
  for (final path in [paths.desktop, paths.icon]) {
    final file = File(path);
    try {
      await file.delete();
    } on PathNotFoundException {
      // Già assente.
    }
  }
  _log.info('voce del menu rimossa da ${paths.applications}');
  await _refresh(refreshDatabase, paths.applications);
}

Future<void> _refresh(
    DesktopDatabaseRefresher? refresher, String directory) async {
  try {
    await (refresher ?? _updateDesktopDatabase)(directory);
  } on Object catch (error) {
    _log.info('cache del menu non aggiornata: $error');
  }
}

/// `update-desktop-database`, se c'è (desktop-file-utils): la cache dei
/// tipi MIME del menu. Molte distribuzioni non lo installano, e i menu
/// leggono comunque la cartella: in quel caso niente.
Future<void> _updateDesktopDatabase(String directory) async {
  final ProcessResult result;
  try {
    result = await Process.run('update-desktop-database', [directory]);
  } on ProcessException {
    _log.fine('update-desktop-database non installato');
    return;
  }
  if (result.exitCode != 0) {
    throw ProcessException('update-desktop-database', [directory],
        '${result.stderr}'.trim(), result.exitCode);
  }
}

Future<bool> _sameText(File file, String content) async {
  try {
    return await file.readAsString() == content;
  } on FileSystemException {
    // Assente o non UTF-8: si riscrive.
    return false;
  }
}

Future<bool> _sameBytes(File file, List<int> bytes) async {
  try {
    if (await file.length() != bytes.length) return false;
    return listEquals(await file.readAsBytes(), bytes);
  } on FileSystemException {
    return false;
  }
}

/// Scrive in un file accanto e lo rinomina: il menu, che guarda la
/// cartella, non legge mai un file a metà. Il nome temporaneo non finisce in
/// `.desktop` né `.png`, quindi il menu lo ignora.
Future<void> _writeAtomically(File file, List<int> bytes) async {
  await file.parent.create(recursive: true);
  final part = File('${file.path}.part');
  try {
    await part.writeAsBytes(bytes, flush: true);
    await part.rename(file.path);
  } on Object {
    try {
      if (await part.exists()) await part.delete();
    } on FileSystemException {
      // Lo sovrascrive il prossimo avvio.
    }
    rethrow;
  }
}
