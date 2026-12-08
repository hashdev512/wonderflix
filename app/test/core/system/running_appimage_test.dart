import 'package:flutter_test/flutter_test.dart';
import 'package:wonderflix/core/system/running_appimage.dart';

void main() {
  const appImage = '/home/u/Applicazioni/WonderFlix-0.43.0-x86_64.AppImage';
  const appDir = '/tmp/.mount_WonderAbC123';
  const exe = '$appDir/usr/bin/wonderflix';
  const desktop = '$appDir/it.wonderflix.WonderFlix.desktop';
  const ours = {'APPIMAGE': appImage, 'APPDIR': appDir};

  bool onlyOurDesktopFile(String path) => path == desktop;

  String? decide(Map<String, String> env,
          {String executable = exe,
          bool Function(String)? exists,
          String Function(String)? resolve}) =>
      runningAppImagePathFrom(env,
          executable: executable,
          fileExists: exists ?? onlyOurDesktopFile,
          resolve: resolve);

  test('dentro la nostra AppImage: il percorso di APPIMAGE', () {
    expect(decide(ours), appImage);
  });

  test('APPIMAGE o APPDIR assenti o vuote: null', () {
    expect(decide(const {}), isNull);
    expect(decide(const {'APPIMAGE': appImage}), isNull);
    expect(decide(const {'APPDIR': appDir}), isNull);
    expect(decide(const {'APPIMAGE': '', 'APPDIR': appDir}), isNull);
    expect(decide(const {'APPIMAGE': appImage, 'APPDIR': ''}), isNull);
  });

  test('avviata da un terminale dentro un\'altra AppImage (es. un IDE): null',
      () {
    // Il runtime dell'IDE passa APPIMAGE e APPDIR a tutti i figli.
    const ide = {
      'APPIMAGE': '/home/u/Applicazioni/IDE.AppImage',
      'APPDIR': '/tmp/.mount_IDEXyz',
    };
    expect(
        decide(ide,
            executable: '/home/u/wonderflix/bundle/wonderflix',
            exists: (path) => path.startsWith('/tmp/.mount_IDEXyz/')),
        isNull);
  });

  test('eseguibile fuori da APPDIR, anche con un prefisso simile: null', () {
    expect(decide(ours, executable: '/usr/bin/wonderflix'), isNull);
    expect(
        decide(ours, executable: '/tmp/.mount_WonderAbC123-altro/wonderflix'),
        isNull);
  });

  test('APPDIR senza il nostro file .desktop: null', () {
    expect(decide(ours, exists: (_) => false), isNull);
    expect(
        decide(ours,
            exists: (path) => path == '$appDir/org.altro.Programma.desktop'),
        isNull);
  });

  test('APPDIR con una barra finale: vale lo stesso', () {
    expect(decide(const {'APPIMAGE': appImage, 'APPDIR': '$appDir/'}),
        appImage);
  });

  test('APPDIR passa per un link: si confronta il percorso risolto', () {
    const linked = {'APPIMAGE': appImage, 'APPDIR': '/run/link-alla-mount'};
    expect(
        decide(linked,
            resolve: (path) =>
                path == '/run/link-alla-mount' ? appDir : path),
        appImage);
    // Senza risolvere il link l'eseguibile non risulta dentro APPDIR.
    expect(decide(linked), isNull);
  });

  test('APPDIR che non si risolve (cartella sparita): null', () {
    expect(
        decide(ours,
            resolve: (path) =>
                throw const FormatException('cartella non trovata')),
        isNull);
  });
}
