import 'dart:io';

import 'package:flutter/foundation.dart';

import 'release_info.dart';

/// Avvia un processo staccato dall'app (che subito dopo esce).
typedef ProcessStarter = Future<void> Function(
    String executable, List<String> arguments);

/// La copia della nuova versione accanto all'AppImage in uso: stessa
/// cartella, quindi stesso filesystem e rinomina atomica (spec §7.2).
const appImagePartName = '.wonderflix-update.part';

/// `true` se in [directory] si possono creare file: ci si prova con un file
/// vuoto, subito cancellato. Una cartella come `/opt` di solito non lo è.
bool canCreateFilesIn(Directory directory, {required int pid}) {
  final probe = File(
      '${directory.path}${Platform.pathSeparator}.wonderflix-write-test-$pid');
  try {
    probe.createSync(exclusive: true);
  } on FileSystemException {
    return false;
  }
  try {
    probe.deleteSync();
  } on FileSystemException {
    // Creato ma non cancellabile: la cartella resta scrivibile.
  }
  return true;
}

/// Sostituisce l'AppImage in uso ([appImagePath], cioè `$APPIMAGE`) con
/// [downloaded], già verificato, e avvia la nuova versione con
/// `--after-update=<pid>`: il runner aspetta che questo processo esca. Poi
/// il chiamante esce con `exit(0)`.
///
/// La nuova versione si copia accanto come [appImagePartName], e la copia
/// si verifica di nuovo con [expectedSha256] (il file scaricato potrebbe
/// essere cambiato dopo il download): se l'hash non torna lancia
/// [StateError]. Poi diventa eseguibile (755) e si rinomina sopra il file in
/// uso. Se un passo fallisce il `.part` si cancella, il file in uso resta
/// intatto e l'errore risale. [downloaded] resta nella cartella dei
/// download: lo toglie la pulizia.
Future<void> replaceAppImage({
  required File downloaded,
  required String expectedSha256,
  required String appImagePath,
  required int pid,
  required ProcessStarter start,
  @visibleForTesting Future<void> Function(String path)? makeExecutable,
  @visibleForTesting Future<void> Function(File part, String target)? rename,
}) async {
  final part = File('${File(appImagePath).parent.path}'
      '${Platform.pathSeparator}$appImagePartName');
  try {
    await downloaded.copy(part.path);
    if (await sha256OfFile(part) != expectedSha256) {
      throw StateError('SHA-256 della copia dell\'AppImage non valido');
    }
    await (makeExecutable ?? _chmod755)(part.path);
    await (rename ?? _rename)(part, appImagePath);
  } on Object {
    try {
      if (await part.exists()) await part.delete();
    } on FileSystemException {
      // Non cancellabile: lo sovrascrive il prossimo tentativo.
    }
    rethrow;
  }
  await start(appImagePath, ['--after-update=$pid']);
}

Future<void> _rename(File part, String target) => part.rename(target);

/// `chmod 755`: `dart:io` non sa cambiare i permessi. Il comando e non la
/// libc via FFI: questo file si compila anche per il web.
Future<void> _chmod755(String path) async {
  final result = await Process.run('chmod', ['755', path]);
  if (result.exitCode != 0) {
    throw FileSystemException('chmod non riuscito', path);
  }
}
