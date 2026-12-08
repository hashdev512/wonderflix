import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:wonderflix/features/update/appimage_installer.dart';
import 'package:wonderflix/features/update/release_info.dart';

void main() {
  final sep = Platform.pathSeparator;
  late Directory temp;
  late Directory appDir;
  late File downloaded;
  late String appImage;
  late List<(String, List<String>)> started;
  // SHA-256 dei byte scaricati ([2, 2, 2, 2]): il .part deve tornare.
  late String expected;

  setUp(() {
    temp = Directory.systemTemp.createTempSync('wf_replace_');
    appDir = Directory('${temp.path}${sep}Applicazioni')..createSync();
    final downloads = Directory('${temp.path}${sep}WonderFlix')..createSync();
    downloaded =
        File('${downloads.path}${sep}WonderFlix-0.2.0-x86_64.AppImage')
          ..writeAsBytesSync(const [2, 2, 2, 2]);
    appImage = '${appDir.path}${sep}WonderFlix-0.1.0-x86_64.AppImage';
    File(appImage).writeAsBytesSync(const [1, 1]);
    started = [];
  });

  setUp(() async => expected = await sha256OfFile(downloaded));

  tearDown(() {
    if (temp.existsSync()) temp.deleteSync(recursive: true);
  });

  File part() => File('${appDir.path}$sep$appImagePartName');

  Future<void> start(String executable, List<String> arguments) async =>
      started.add((executable, arguments));

  // Su Windows (CI) `File.rename` sopra un file esistente potrebbe non
  // riuscire: lì si toglie prima la destinazione. Su Linux si usa quella vera.
  Future<void> Function(File, String)? portableRename() => Platform.isLinux
      ? null
      : (part, target) async {
          final existing = File(target);
          if (existing.existsSync()) existing.deleteSync();
          await part.rename(target);
        };

  test('successo: contenuto nuovo, niente .part, riavvio con --after-update',
      () async {
    final madeExecutable = <String>[];
    await replaceAppImage(
      downloaded: downloaded,
      expectedSha256: expected,
      appImagePath: appImage,
      pid: 4242,
      start: start,
      makeExecutable: (path) async => madeExecutable.add(path),
      rename: portableRename(),
    );
    expect(File(appImage).readAsBytesSync(), [2, 2, 2, 2]);
    expect(part().existsSync(), isFalse);
    // chmod sul .part, prima della rinomina.
    expect(madeExecutable, [part().path]);
    expect(started.single.$1, appImage);
    expect(started.single.$2, ['--after-update=4242']);
    // Il file scaricato resta: la pulizia della cartella dei download lo
    // toglie dopo.
    expect(downloaded.existsSync(), isTrue);
    expect(appDir.listSync(), hasLength(1));
  });

  test('successo su Linux: permessi 755', () async {
    await replaceAppImage(
        downloaded: downloaded,
        expectedSha256: expected,
        appImagePath: appImage,
        pid: 1,
        start: start);
    expect(File(appImage).statSync().mode & 0x1ff, 0x1ed);
    expect(part().existsSync(), isFalse);
  }, skip: Platform.isLinux ? false : 'chmod solo su Linux');

  test('rinomina che fallisce: file in uso intatto, .part tolto, errore su',
      () async {
    final attempt = replaceAppImage(
      downloaded: downloaded,
      expectedSha256: expected,
      appImagePath: appImage,
      pid: 1,
      start: start,
      makeExecutable: (_) async {},
      rename: (part, target) async {
        expect(part.existsSync(), isTrue, reason: 'la copia c\'è');
        throw FileSystemException('rinomina non riuscita', target);
      },
    );
    await expectLater(attempt, throwsA(isA<FileSystemException>()));
    expect(File(appImage).readAsBytesSync(), [1, 1]);
    expect(part().existsSync(), isFalse);
    expect(started, isEmpty);
  });

  test('chmod che fallisce: file in uso intatto, .part tolto', () async {
    final attempt = replaceAppImage(
      downloaded: downloaded,
      expectedSha256: expected,
      appImagePath: appImage,
      pid: 1,
      start: start,
      makeExecutable: (path) async =>
          throw FileSystemException('chmod non riuscito', path),
      rename: portableRename(),
    );
    await expectLater(attempt, throwsA(isA<FileSystemException>()));
    expect(File(appImage).readAsBytesSync(), [1, 1]);
    expect(part().existsSync(), isFalse);
    expect(started, isEmpty);
  });

  test('copia che fallisce: file in uso intatto, anche un .part vecchio tolto',
      () async {
    // Un .part rimasto da un tentativo interrotto.
    part().writeAsBytesSync(const [9]);
    downloaded.deleteSync();
    final attempt = replaceAppImage(
      downloaded: downloaded,
      expectedSha256: expected,
      appImagePath: appImage,
      pid: 1,
      start: start,
      makeExecutable: (_) async {},
      rename: portableRename(),
    );
    await expectLater(attempt, throwsA(isA<FileSystemException>()));
    expect(File(appImage).readAsBytesSync(), [1, 1]);
    expect(part().existsSync(), isFalse);
    expect(started, isEmpty);
  });

  test('avvio che fallisce dopo la rinomina: l\'errore risale', () async {
    final attempt = replaceAppImage(
      downloaded: downloaded,
      expectedSha256: expected,
      appImagePath: appImage,
      pid: 1,
      start: (_, _) async =>
          throw const ProcessException('WonderFlix', [], 'negato', 13),
      makeExecutable: (_) async {},
      rename: portableRename(),
    );
    await expectLater(attempt, throwsA(isA<ProcessException>()));
    // Il file è già la versione nuova, completa: resta usabile.
    expect(File(appImage).readAsBytesSync(), [2, 2, 2, 2]);
    expect(part().existsSync(), isFalse);
  });

  test('copia diversa dall\'hash atteso: .part tolto, file in uso intatto',
      () async {
    var renamed = false;
    final attempt = replaceAppImage(
      downloaded: downloaded,
      expectedSha256: '0' * 64,
      appImagePath: appImage,
      pid: 1,
      start: start,
      makeExecutable: (_) async {},
      rename: (part, target) async => renamed = true,
    );
    await expectLater(attempt, throwsA(isA<StateError>()));
    expect(renamed, isFalse);
    expect(File(appImage).readAsBytesSync(), [1, 1]);
    expect(part().existsSync(), isFalse);
    expect(started, isEmpty);
  });

  test('file scaricato cambiato dopo la verifica: niente rinomina', () async {
    // Qualcuno l'ha sostituito tra il download e "Aggiorna".
    downloaded.writeAsBytesSync(const [6, 6, 6, 6]);
    final attempt = replaceAppImage(
      downloaded: downloaded,
      expectedSha256: expected,
      appImagePath: appImage,
      pid: 1,
      start: start,
      makeExecutable: (_) async {},
      rename: portableRename(),
    );
    await expectLater(attempt, throwsA(isA<StateError>()));
    expect(File(appImage).readAsBytesSync(), [1, 1]);
    expect(part().existsSync(), isFalse);
  });

  test('canCreateFilesIn: sì in una cartella scrivibile, senza lasciare file',
      () {
    expect(canCreateFilesIn(appDir, pid: 7), isTrue);
    expect(appDir.listSync(), hasLength(1));
  });

  test('canCreateFilesIn: no se la cartella non c\'è', () {
    expect(canCreateFilesIn(Directory('${appDir.path}${sep}manca'), pid: 7),
        isFalse);
  });

  test('canCreateFilesIn: no in una cartella in sola lettura (Linux)', () {
    final readOnly = Directory('${temp.path}${sep}opt')..createSync();
    Process.runSync('chmod', ['555', readOnly.path]);
    addTearDown(() => Process.runSync('chmod', ['755', readOnly.path]));
    expect(canCreateFilesIn(readOnly, pid: 7), isFalse);
  },
      skip: !Platform.isLinux
          ? 'permessi POSIX solo su Linux'
          : Process.runSync('id', ['-u']).stdout.toString().trim() == '0'
              ? 'root scrive ovunque'
              : false);
}
