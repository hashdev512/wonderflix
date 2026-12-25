import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:pub_semver/pub_semver.dart';
import 'package:wonderflix/features/update/release_info.dart';

Map<String, dynamic> releaseJson({
  String tag = 'v0.2.0',
  String body = '## Novità\n- Più veloce',
  bool draft = false,
  bool prerelease = false,
  List<String>? assets,
  bool htmlUrl = true,
}) =>
    {
      'tag_name': tag,
      if (htmlUrl) 'html_url': 'https://github.com/o/r/releases/tag/$tag',
      'body': body,
      'draft': draft,
      'prerelease': prerelease,
      'assets': [
        for (final name in assets ??
            [
              'WonderFlix-Setup-0.2.0.exe',
              'WonderFlix-Setup-0.2.0.exe.sha256',
            ])
          {
            'name': name,
            'browser_download_url': 'https://github.com/o/r/releases/download/$tag/$name',
          },
      ],
    };

/// Su Windows, salvo [target] diverso.
ReleaseInfo? parse(Map<String, dynamic> json,
        {UpdateTarget target = UpdateTarget.windows}) =>
    parseRelease(json, target: target);

void main() {
  test('parseRelease: versione, note, installer e checksum', () {
    final release = parse(releaseJson())!;
    expect(release.version, Version(0, 2, 0));
    expect(release.notes, '## Novità\n- Più veloce');
    expect(release.minVersion, isNull);
    expect(release.installerName, 'WonderFlix-Setup-0.2.0.exe');
    expect(release.installerUrl.toString(),
        'https://github.com/o/r/releases/download/v0.2.0/WonderFlix-Setup-0.2.0.exe');
    expect(release.checksumUrl.path, endsWith('WonderFlix-Setup-0.2.0.exe.sha256'));
  });

  test('parseRelease: tag senza "v"', () {
    expect(parse(releaseJson(tag: '0.2.0'))!.version, Version(0, 2, 0));
  });

  test('parseRelease: bozze, pre-release e tag non validi vengono ignorati', () {
    expect(parse(releaseJson(draft: true)), isNull);
    expect(parse(releaseJson(prerelease: true)), isNull);
    expect(parse(releaseJson(tag: 'v0.2.0-beta.1')), isNull);
    expect(parse(releaseJson(tag: 'nightly')), isNull);
  });

  test('parseRelease: senza installer o checksum non c\'è aggiornamento', () {
    expect(parse(releaseJson(assets: ['WonderFlix-Setup-0.2.0.exe'])),
        isNull);
    expect(
        parse(releaseJson(assets: ['WonderFlix-Setup-0.2.0.exe.sha256'])),
        isNull);
  });

  test('parseRelease sulla TV: l\'APK al posto dell\'installer', () {
    final both = releaseJson(assets: [
      'WonderFlix-Setup-0.2.0.exe',
      'WonderFlix-Setup-0.2.0.exe.sha256',
      'WonderFlix-TV-0.2.0.apk',
      'WonderFlix-TV-0.2.0.apk.sha256',
    ]);
    final tv = parse(both, target: UpdateTarget.tv)!;
    expect(tv.installerName, 'WonderFlix-TV-0.2.0.apk');
    expect(tv.installerUrl.path, endsWith('WonderFlix-TV-0.2.0.apk'));
    expect(tv.checksumUrl.path, endsWith('WonderFlix-TV-0.2.0.apk.sha256'));
    expect(parse(both)!.installerName, 'WonderFlix-Setup-0.2.0.exe');
  });

  test('parseRelease sulla TV: release senza APK, nessun aggiornamento', () {
    expect(parse(releaseJson(), target: UpdateTarget.tv), isNull);
    expect(
        parse(
            releaseJson(assets: [
              'WonderFlix-TV-0.2.0.apk',
            ]),
            target: UpdateTarget.tv),
        isNull);
  });

  test('parseRelease su Linux: l\'AppImage al posto dell\'installer', () {
    final all = releaseJson(assets: [
      'WonderFlix-Setup-0.2.0.exe',
      'WonderFlix-Setup-0.2.0.exe.sha256',
      'WonderFlix-TV-0.2.0.apk',
      'WonderFlix-TV-0.2.0.apk.sha256',
      'WonderFlix-0.2.0-x86_64.AppImage',
      'WonderFlix-0.2.0-x86_64.AppImage.sha256',
    ]);
    final linux = parse(all, target: UpdateTarget.linux)!;
    expect(linux.installerName, 'WonderFlix-0.2.0-x86_64.AppImage');
    expect(linux.installerUrl.path, endsWith('WonderFlix-0.2.0-x86_64.AppImage'));
    expect(linux.checksumUrl.path,
        endsWith('WonderFlix-0.2.0-x86_64.AppImage.sha256'));
    expect(parse(all, target: UpdateTarget.windows)!.installerName,
        'WonderFlix-Setup-0.2.0.exe');
    expect(parse(all, target: UpdateTarget.tv)!.installerName,
        'WonderFlix-TV-0.2.0.apk');
  });

  test('parseRelease su Linux: release con solo .exe e .apk, nessun aggiornamento',
      () {
    final noAppImage = releaseJson(assets: [
      'WonderFlix-Setup-0.2.0.exe',
      'WonderFlix-Setup-0.2.0.exe.sha256',
      'WonderFlix-TV-0.2.0.apk',
      'WonderFlix-TV-0.2.0.apk.sha256',
    ]);
    expect(parse(noAppImage, target: UpdateTarget.linux), isNull);
    expect(
        parse(releaseJson(assets: ['WonderFlix-0.2.0-x86_64.AppImage']),
            target: UpdateTarget.linux),
        isNull);
  });

  test('parseRelease: la pagina della release viene da html_url', () {
    expect(parse(releaseJson())!.releasePageUrl.toString(),
        'https://github.com/o/r/releases/tag/v0.2.0');
    expect(parse(releaseJson(htmlUrl: false))!.releasePageUrl, isNull);
  });

  test('marcatore min-version: letto e tolto dalle note', () {
    const body = 'Correzione importante.\n\n<!-- wonderflix:min-version=0.2.0 -->';
    final release = parse(releaseJson(body: body))!;
    expect(release.minVersion, Version(0, 2, 0));
    expect(release.notes, 'Correzione importante.');
    expect(minVersionFrom('<!--wonderflix:min-version=1.0.0-->'), Version(1, 0, 0));
    expect(minVersionFrom('<!-- wonderflix:min-version=boh -->'), isNull);
    expect(minVersionFrom('nessun marcatore'), isNull);
  });

  group('note localizzate', () {
    test('blocchi en e it separati da --- in qualsiasi ordine', () {
      const enFirst = '''
<!-- wonderflix:notes lang=en -->
## What's new
- Faster

<!-- /wonderflix:notes -->

---

<!-- wonderflix:notes lang=it -->
## Novità
- Più veloce

<!-- /wonderflix:notes -->
''';
      const itFirst = '''
<!-- wonderflix:notes lang=it -->
## Novità
- Più veloce

<!-- /wonderflix:notes -->

---

<!-- wonderflix:notes lang=en -->
## What's new
- Faster

<!-- /wonderflix:notes -->
''';
      for (final body in [enFirst, itFirst]) {
        final release = parse(releaseJson(body: body))!;
        expect(release.localizedNotes.keys, unorderedEquals(['en', 'it']));
        expect(release.notesForLanguage('en'), "## What's new\n- Faster");
        expect(release.notesForLanguage('it'), '## Novità\n- Più veloce');
        expect(release.notesForLanguage('en'), isNot(contains('---')));
        expect(release.notesForLanguage('it'), isNot(contains('---')));
        expect(release.notes, isNot(contains('wonderflix:notes')));
        expect(release.notes, contains('Faster'));
        expect(release.notes, contains('Più veloce'));
      }
    });

    test('tollera maiuscole, spazi e codici regionali', () {
      const body = '''
<!--  wonderflix:notes  lang=EN-US  -->
- Faster
<!--  /WONDERFLIX:NOTES  -->

<!--   WONDERFLIX:NOTES   LANG=it_IT   -->
- Più veloce
<!--/wonderflix:notes-->
''';
      final release = parse(releaseJson(body: body))!;
      expect(release.localizedNotes, {
        'en': '- Faster',
        'it': '- Più veloce',
      });
      expect(release.notesForLanguage('en-US'), '- Faster');
      expect(release.notesForLanguage('  IT_it '), '- Più veloce');
      expect(release.notesForLanguage('EN'), '- Faster');
    });

    test('min-version fuori e dentro un blocco: letto e rimosso dalle note',
        () {
      const outside = '''
<!-- wonderflix:min-version=0.2.0 -->

<!-- wonderflix:notes lang=en -->
- Faster

<!-- /wonderflix:notes -->

---

<!-- wonderflix:notes lang=it -->
- Più veloce

<!-- /wonderflix:notes -->
''';
      const inside = '''
<!-- wonderflix:notes lang=en -->
- Faster
<!-- wonderflix:min-version=0.2.0 -->

<!-- /wonderflix:notes -->

---

<!-- wonderflix:notes lang=it -->
- Più veloce

<!-- /wonderflix:notes -->
''';
      for (final body in [outside, inside]) {
        final release = parse(releaseJson(body: body))!;
        expect(release.minVersion, Version(0, 2, 0));
        expect(release.notesForLanguage('en'), '- Faster');
        expect(release.notesForLanguage('it'), '- Più veloce');
        expect(release.notes, isNot(contains('min-version')));
      }
    });

    test('lingua mancante: ripiego su en, poi it, poi prima disponibile', () {
      final itOnly = parse(releaseJson(body: '''
<!-- wonderflix:notes lang=it -->
- Solo italiano
<!-- /wonderflix:notes -->
'''))!;
      expect(itOnly.notesForLanguage('en'), '- Solo italiano');
      expect(itOnly.notesForLanguage('fr'), '- Solo italiano');

      final enOnly = parse(releaseJson(body: '''
<!-- wonderflix:notes lang=en -->
- English only
<!-- /wonderflix:notes -->
'''))!;
      expect(enOnly.notesForLanguage('it'), '- English only');
      expect(enOnly.notesForLanguage('fr'), '- English only');

      // `it` prima di `en` per verificare la priorità esplicita di `en`.
      final both = parse(releaseJson(body: '''
<!-- wonderflix:notes lang=it -->
- Italiano
<!-- /wonderflix:notes -->
<!-- wonderflix:notes lang=en -->
- English
<!-- /wonderflix:notes -->
'''))!;
      expect(both.notesForLanguage('fr'), '- English');

      final deOnly = parse(releaseJson(body: '''
<!-- wonderflix:notes lang=de -->
- Nur Deutsch
<!-- /wonderflix:notes -->
'''))!;
      expect(deOnly.notesForLanguage('fr'), '- Nur Deutsch');
    });

    test('body legacy senza marcatori: note complete per ogni lingua', () {
      const body = '## Novità\n- Più veloce\n\n<!-- wonderflix:min-version=0.2.0 -->';
      final release = parse(releaseJson(body: body))!;
      expect(release.localizedNotes, isEmpty);
      expect(release.notesForLanguage('it'), '## Novità\n- Più veloce');
      expect(release.notesForLanguage('en'), '## Novità\n- Più veloce');
      expect(release.notesForLanguage('fr'), '## Novità\n- Più veloce');
    });

    test('blocchi vuoti ignorati e marcatori sparsi rimossi dal ripiego', () {
      const onlyEmpty = '''
<!-- wonderflix:notes lang=en -->  
<!-- /wonderflix:notes -->
''';
      final emptyRelease = parse(releaseJson(body: onlyEmpty))!;
      expect(emptyRelease.localizedNotes, isEmpty);
      expect(emptyRelease.notes, isEmpty);
      expect(emptyRelease.notesForLanguage('en'), isEmpty);

      const emptyEnWithIt = '''
<!-- wonderflix:notes lang=en -->   
<!-- /wonderflix:notes -->
<!-- wonderflix:notes lang=it -->
- Solo italiano
<!-- /wonderflix:notes -->
''';
      final partialRelease = parse(releaseJson(body: emptyEnWithIt))!;
      expect(partialRelease.localizedNotes, {'it': '- Solo italiano'});
      expect(partialRelease.notesForLanguage('en'), '- Solo italiano');

      const stray = '''
<!-- wonderflix:notes lang=en -->
- Riga libera
<!-- /wonderflix:notes -->
<!-- wonderflix:notes lang=it -->
''';
      expect(
        releaseNotesForDisplay(stray),
        '- Riga libera',
      );
      expect(
        releaseNotesForDisplay('<!-- wonderflix:notes lang=en -->- Senza chiusura'),
        '- Senza chiusura',
      );
    });

    test('blocchi duplicati per la stessa lingua vengono uniti', () {
      const body = '''
<!-- wonderflix:notes lang=en -->
- First change
<!-- /wonderflix:notes -->

<!-- wonderflix:notes lang=en -->
   
<!-- /wonderflix:notes -->

<!-- wonderflix:notes lang=EN-US -->
- Second change
<!-- /wonderflix:notes -->
''';
      final release = parse(releaseJson(body: body))!;
      expect(release.localizedNotes, {
        'en': '- First change\n\n- Second change',
      });
    });
  });

  test('parseSha256File: hash in minuscolo, anche con nome e spazi', () {
    const hash =
        'ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad';
    expect(parseSha256File('$hash  WonderFlix-Setup-0.2.0.exe\n'), hash);
    expect(parseSha256File(hash.toUpperCase()), hash);
    expect(parseSha256File('non un hash'), isNull);
    expect(parseSha256File(''), isNull);
  });

  test('sha256OfFile', () async {
    final temp = Directory.systemTemp.createTempSync('wf_sha_');
    addTearDown(() => temp.deleteSync(recursive: true));
    final file = File('${temp.path}${Platform.pathSeparator}a.txt')
      ..writeAsStringSync('abc');
    expect(await sha256OfFile(file),
        'ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad');
  });
}
