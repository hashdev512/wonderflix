import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:wonderflix/core/system/desktop_entry.dart';

/// Riga `Exec=` di [content], senza la chiave.
String _exec(String content) => content
    .split('\n')
    .singleWhere((line) => line.startsWith('Exec='))
    .substring('Exec='.length);

/// Il primo argomento di un valore di `Exec`, letto come dice la spec
/// Desktop Entry: prima l'escape delle stringhe, poi `%%`, poi le virgolette.
String _firstArgument(String exec) {
  final unescaped = exec.replaceAllMapped(
      RegExp(r'\\(.)'),
      (m) => switch (m[1]!) {
            's' => ' ',
            'n' => '\n',
            't' => '\t',
            'r' => '\r',
            final c => c,
          });
  final literal = unescaped.replaceAll('%%', '\u0000');
  expect(literal.startsWith('"'), isTrue);
  final buffer = StringBuffer();
  for (var i = 1; i < literal.length; i++) {
    final c = literal[i];
    if (c == '"') {
      // Dopo la virgoletta di chiusura solo lo spazio e il codice di campo.
      expect(literal.substring(i + 1), ' %U');
      return buffer.toString().replaceAll('\u0000', '%');
    }
    if (c == '\\') {
      i++;
      expect(r'"`$\'.contains(literal[i]), isTrue,
          reason: 'escape non previsto: \\${literal[i]}');
      buffer.write(literal[i]);
    } else {
      expect(r'"`$\'.contains(c), isFalse,
          reason: 'carattere senza escape: $c');
      buffer.write(c);
    }
  }
  fail('virgolette non chiuse in $exec');
}

void main() {
  group('desktopEntryContent', () {
    test('le chiavi del menu', () {
      final content =
          desktopEntryContent(appImagePath: '/home/u/WonderFlix.AppImage');
      final lines = content.split('\n');
      expect(lines.first, '[Desktop Entry]');
      expect(
          lines,
          containsAll([
            'Type=Application',
            'Name=WonderFlix',
            'Exec="/home/u/WonderFlix.AppImage" %U',
            'Icon=it.wonderflix.WonderFlix',
            'StartupWMClass=it.wonderflix.WonderFlix',
            'Categories=AudioVideo;Video;Player;',
            'Terminal=false',
          ]));
      expect(content.endsWith('\n'), isTrue);
    });

    test('percorso con spazi: tra virgolette, senza altri escape', () {
      final content = desktopEntryContent(
          appImagePath: '/home/u/Le mie app/WonderFlix 0.1.AppImage');
      expect(_exec(content), '"/home/u/Le mie app/WonderFlix 0.1.AppImage" %U');
    });

    test(r'percorso con $: escape nelle virgolette e poi nella stringa', () {
      final content = desktopEntryContent(
          appImagePath: r'/home/u/$HOME/WonderFlix.AppImage');
      expect(_exec(content), r'"/home/u/\\$HOME/WonderFlix.AppImage" %U');
    });

    test(r'virgolette, accento grave, barra rovesciata e %', () {
      expect(_exec(desktopEntryContent(appImagePath: '/a"b')), r'"/a\\"b" %U');
      expect(_exec(desktopEntryContent(appImagePath: '/a`b')), r'"/a\\`b" %U');
      expect(
          _exec(desktopEntryContent(appImagePath: r'/a\b')), r'"/a\\\\b" %U');
      expect(_exec(desktopEntryContent(appImagePath: '/a%b')), '"/a%%b" %U');
    });

    test('il percorso si rilegge uguale', () {
      for (final path in [
        '/home/u/WonderFlix.AppImage',
        '/home/u/Le mie app/WonderFlix.AppImage',
        r'/home/u/$(rm -rf ~)/`id`/a\"b\\c/100% "vero"/WonderFlix.AppImage',
        '/home/u/àèì 漢字/WonderFlix.AppImage',
        '/home/u/a\tb/WonderFlix.AppImage',
        '/home/u/a\nb\r/WonderFlix.AppImage',
      ]) {
        final content = desktopEntryContent(appImagePath: path);
        expect(_firstArgument(_exec(content)), path, reason: path);
        // Una riga sola per chiave anche con caratteri di controllo.
        expect(content.split('\n').where((l) => l.startsWith('Exec=')),
            hasLength(1));
      }
    });

    test('altri caratteri di controllo: nessun file non valido', () {
      for (final path in ['/home/u/a\bb.AppImage', '/home/u/\u007f.AppImage']) {
        expect(() => desktopEntryContent(appImagePath: path),
            throwsArgumentError);
      }
    });
  });

  group('dataHomeFrom', () {
    test(r'XDG_DATA_HOME assoluto, altrimenti $HOME/.local/share', () {
      final absolute = Directory.systemTemp.path;
      expect(dataHomeFrom({'XDG_DATA_HOME': absolute, 'HOME': '/home/u'}),
          absolute);
      final sep = Platform.pathSeparator;
      final fallback = '/home/u$sep.local${sep}share';
      expect(dataHomeFrom({'XDG_DATA_HOME': 'relativa', 'HOME': '/home/u'}),
          fallback);
      expect(dataHomeFrom({'XDG_DATA_HOME': '', 'HOME': '/home/u'}), fallback);
      expect(dataHomeFrom({'HOME': '/home/u'}), fallback);
    });

    test('senza HOME né XDG_DATA_HOME non c\'è una cartella', () {
      expect(dataHomeFrom(const {}), isNull);
      expect(dataHomeFrom(const {'HOME': ''}), isNull);
    });
  });

  group('installDesktopEntry e removeDesktopEntry', () {
    final sep = Platform.pathSeparator;
    late Directory temp;
    late Map<String, String> env;
    late List<String> refreshed;
    late int iconLoads;
    const icon = [137, 80, 78, 71, 1, 2, 3];

    setUp(() {
      temp = Directory.systemTemp.createTempSync('wf_desktop_');
      env = {'XDG_DATA_HOME': temp.path, 'HOME': '${temp.path}${sep}casa'};
      refreshed = [];
      iconLoads = 0;
    });

    tearDown(() {
      if (temp.existsSync()) temp.deleteSync(recursive: true);
    });

    File desktopFile() => File('${temp.path}${sep}applications$sep'
        'it.wonderflix.WonderFlix.desktop');
    File iconFile() => File('${temp.path}${sep}icons${sep}hicolor$sep'
        '256x256${sep}apps${sep}it.wonderflix.WonderFlix.png');

    Future<void> install(String appImage) => installDesktopEntry(
          appImagePath: appImage,
          env: env,
          iconBytes: () async {
            iconLoads++;
            return icon;
          },
          refreshDatabase: (dir) async => refreshed.add(dir),
        );

    test('scrive i due file e aggiorna il database del menu', () async {
      await install('/home/u/WonderFlix.AppImage');
      expect(desktopFile().readAsStringSync(),
          desktopEntryContent(appImagePath: '/home/u/WonderFlix.AppImage'));
      expect(iconFile().readAsBytesSync(), icon);
      expect(refreshed, ['${temp.path}${sep}applications']);
      // Nessun file temporaneo lasciato accanto.
      expect(desktopFile().parent.listSync(), hasLength(1));
      expect(iconFile().parent.listSync(), hasLength(1));
    });

    test('con lo stesso contenuto non riscrive niente', () async {
      await install('/home/u/WonderFlix.AppImage');
      final old = DateTime(2020);
      desktopFile().setLastModifiedSync(old);
      iconFile().setLastModifiedSync(old);
      refreshed.clear();

      await install('/home/u/WonderFlix.AppImage');
      expect(desktopFile().lastModifiedSync(), old);
      expect(iconFile().lastModifiedSync(), old);
      expect(refreshed, isEmpty);
    });

    test('AppImage spostata: cambia solo il file .desktop', () async {
      await install('/home/u/WonderFlix.AppImage');
      final old = DateTime(2020);
      iconFile().setLastModifiedSync(old);
      refreshed.clear();

      await install('/home/u/Applicazioni/WonderFlix.AppImage');
      expect(
          desktopFile().readAsStringSync(),
          desktopEntryContent(
              appImagePath: '/home/u/Applicazioni/WonderFlix.AppImage'));
      expect(iconFile().lastModifiedSync(), old);
      expect(refreshed, hasLength(1));
    });

    test('icona cambiata o rovinata: si riscrive', () async {
      await install('/home/u/WonderFlix.AppImage');
      iconFile().writeAsBytesSync(const [1, 2]);
      await install('/home/u/WonderFlix.AppImage');
      expect(iconFile().readAsBytesSync(), icon);
      expect(iconLoads, 2);
    });

    test(r'senza XDG_DATA_HOME va in $HOME/.local/share', () async {
      env.remove('XDG_DATA_HOME');
      await install('/home/u/WonderFlix.AppImage');
      expect(
          File('${temp.path}${sep}casa$sep.local${sep}share${sep}applications'
                  '${sep}it.wonderflix.WonderFlix.desktop')
              .existsSync(),
          isTrue);
      expect(desktopFile().existsSync(), isFalse);
    });

    test('senza una cartella dei dati lancia, senza scrivere', () async {
      env = const {};
      await expectLater(install('/home/u/WonderFlix.AppImage'),
          throwsA(isA<StateError>()));
      expect(refreshed, isEmpty);
    });

    test('percorso non scrivibile nel .desktop: nessun file', () async {
      await expectLater(install('/home/u/a\bb.AppImage'), throwsArgumentError);
      expect(iconFile().existsSync(), isFalse);
      expect(desktopFile().existsSync(), isFalse);
    });

    test('il database che non si aggiorna non ferma niente', () async {
      await installDesktopEntry(
        appImagePath: '/home/u/WonderFlix.AppImage',
        env: env,
        iconBytes: () async => icon,
        refreshDatabase: (dir) async => throw const ProcessException(
            'update-desktop-database', [], 'non trovato'),
      );
      expect(desktopFile().existsSync(), isTrue);
      expect(iconFile().existsSync(), isTrue);
    });

    test('removeDesktopEntry cancella i due file', () async {
      await install('/home/u/WonderFlix.AppImage');
      refreshed.clear();
      await removeDesktopEntry(
          env: env, refreshDatabase: (dir) async => refreshed.add(dir));
      expect(desktopFile().existsSync(), isFalse);
      expect(iconFile().existsSync(), isFalse);
      expect(refreshed, ['${temp.path}${sep}applications']);
    });

    test('removeDesktopEntry: anche se ne manca uno, o tutti e due', () async {
      await install('/home/u/WonderFlix.AppImage');
      iconFile().deleteSync();
      await removeDesktopEntry(env: env, refreshDatabase: (_) async {});
      expect(desktopFile().existsSync(), isFalse);

      await install('/home/u/WonderFlix.AppImage');
      desktopFile().deleteSync();
      await removeDesktopEntry(env: env, refreshDatabase: (_) async {});
      expect(iconFile().existsSync(), isFalse);

      await removeDesktopEntry(env: env, refreshDatabase: (_) async {});
    });
  });
}
