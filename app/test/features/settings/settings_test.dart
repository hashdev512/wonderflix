import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:logging/logging.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:wonderflix/app/providers.dart';
import 'package:wonderflix/app/window_setup.dart';
import 'package:wonderflix/core/jellyfin/api_exception.dart';
import 'package:wonderflix/core/platform/host_platform.dart';
import 'package:wonderflix/features/account/account_providers.dart';
import 'package:wonderflix/features/auth/session_controller.dart';
import 'package:wonderflix/features/admin/admin_kit.dart';
import 'package:wonderflix/features/home/home_rows_editor.dart';
import 'package:wonderflix/features/settings/diagnostics.dart';
import 'package:wonderflix/features/settings/language_preferences.dart';
import 'package:wonderflix/features/settings/locale_controller.dart';
import 'package:wonderflix/features/settings/settings_screen.dart';
import 'package:wonderflix/features/settings/settings_kit.dart';
import 'package:wonderflix/features/settings/settings_nav.dart';
import 'package:wonderflix/features/settings/support_section.dart';
import 'package:wonderflix/features/update/update_controller.dart';
import 'package:wonderflix/features/watch_party/watch_party_providers.dart';
import 'package:wonderflix/ui/user_avatar.dart';

import '../../support/fake_session_controller.dart';
import '../../support/home_fakes.dart';
import '../../support/pump_app.dart';
import '../../support/settings_fakes.dart';
import '../../support/test_data.dart';

/// Il titolo di una sezione, per id.
Key _section(String id) => ValueKey('settings-section-$id');


/// Lo scorrimento della pagina (la colonna ne ha uno suo).
ScrollableState _pageScroll(WidgetTester tester) => tester.state(find
    .descendant(
        of: find.byWidgetPredicate((w) =>
            w is SingleChildScrollView && w.controller != null),
        matching: find.byType(Scrollable))
    .first);

void main() {
  test('LocaleController salva e rilegge la lingua', () async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final container = ProviderContainer.test(
      overrides: [sharedPreferencesProvider.overrideWithValue(prefs)],
    );
    expect(container.read(localeProvider), isNull);
    await container.read(localeProvider.notifier).set(const Locale('en'));
    expect(container.read(localeProvider), const Locale('en'));
    expect(prefs.getString('locale'), 'en');
    await container.read(localeProvider.notifier).set(null);
    expect(prefs.getString('locale'), isNull);
  });

  testWidgets('schermata: utente, lingua, versione, esci', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final session = FakeSessionController(const SessionSignedIn(testUser));
    // Alta abbastanza da avere i pulsanti dell'account (sotto l'avatar)
    // senza scorrere.
    await pumpApp(tester, const Scaffold(body: SettingsScreen()),
        surfaceSize: const Size(1440, 1700),
        overrides: [
      sharedPreferencesProvider.overrideWithValue(prefs),
      // Niente plugin nei test di Impostazioni: senza, la sezione Account
      // chiederebbe `Info` per i contatti.
      accountAvailableProvider.overrideWithValue(false),
      clientInfoProvider.overrideWithValue(testClientInfo),
      sessionControllerProvider.overrideWith(() => session),
      userConfigApiProvider.overrideWithValue(FakeUserConfigApi()),
      ...homeSettingsOverrides(),
      // "Cambia profilo" legge il watch party: niente eventi del server.
      watchPartyEventsProvider.overrideWithValue(const Stream.empty()),
    ]);

    expect(find.text('Mario'), findsOneWidget);
    expect(find.byType(UserAvatar), findsOneWidget);
    expect(find.text('Cambia password'), findsOneWidget);
    // Account è la prima sezione, App viene dopo.
    expect(tester.getTopLeft(find.byKey(_section('account'))).dy,
        lessThan(tester.getTopLeft(find.byKey(_section('app'))).dy));
    await tester.tap(find.byKey(const Key('settings-change-image')));
    await tester.pumpAndSettle();
    expect(find.text('Immagine di Mario'), findsOneWidget);
    await tester.tapAt(const Offset(5, 5));
    await tester.pumpAndSettle();
    // Nel largo la versione sta in fondo alla colonna.
    expect(find.text('WonderFlix 0.0.1'), findsOneWidget);

    await tester.ensureVisible(find.text('English'));
    await tester.tap(find.text('English'));
    await tester.pump();
    expect(prefs.getString('locale'), 'en');

    await tester.ensureVisible(find.text('Cambia profilo'));
    await tester.tap(find.text('Cambia profilo'));
    await tester.pump();
    expect(session.switchCalls, 1);
    // Il fake è passato a "Chi guarda?": di nuovo dentro, per provare Esci.
    session.set(const SessionSignedIn(testUser));
    await tester.pump();

    await tester.ensureVisible(find.text('Esci'));
    await tester.tap(find.text('Esci'));
    await tester.pump();
    expect(session.logoutCalls, 1);
  });

  testWidgets('sezione Riproduzione: qualità, interruttori; dimensione dei sottotitoli',
      (tester) async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    await pumpApp(tester, const Scaffold(body: SettingsScreen()),
        surfaceSize: const Size(1440, 2400),
        overrides: [
      sharedPreferencesProvider.overrideWithValue(prefs),
      accountAvailableProvider.overrideWithValue(false),
      clientInfoProvider.overrideWithValue(testClientInfo),
      sessionControllerProvider.overrideWith(
          () => FakeSessionController(const SessionSignedIn(testUser))),
      userConfigApiProvider.overrideWithValue(FakeUserConfigApi()),
      ...homeSettingsOverrides(),
    ]);

    expect(find.byKey(_section('playback')), findsOneWidget);
    expect(find.text('Riproduzione'), findsNWidgets(2));
    await tester.tap(find.byKey(const Key('player-quality')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Media (8 Mbps)').last);
    await tester.pumpAndSettle();
    expect(prefs.getString('player.quality'), 'mbps8');

    await tester.tap(find.text('Grandi'));
    await tester.pump();
    expect(prefs.getDouble('player.subtitleScale'), 1.0);
    await tester.tap(find.text('Molto piccoli'));
    await tester.pump();
    expect(prefs.getDouble('player.subtitleScale'), 0.45);

    await tester.tap(find.text('Decodifica hardware'));
    await tester.pump();
    expect(prefs.getBool('player.hardwareDecoding'), isFalse);

    await tester.tap(find.text('Salta automaticamente intro e riassunti'));
    await tester.pump();
    expect(prefs.getBool('player.autoSkipIntro'), isTrue);

    await tester.tap(find.text('Avvia automaticamente il prossimo episodio'));
    await tester.pump();
    expect(prefs.getBool('player.autoplayNext'), isFalse);
  });

  testWidgets('dimensioni dei sottotitoli nella finestra più stretta',
      (tester) async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    await pumpApp(tester, const Scaffold(body: SettingsScreen()),
        surfaceSize: Size(minWindowSize.width, 1600),
        overrides: [
      sharedPreferencesProvider.overrideWithValue(prefs),
      accountAvailableProvider.overrideWithValue(false),
      clientInfoProvider.overrideWithValue(testClientInfo),
      sessionControllerProvider.overrideWith(
          () => FakeSessionController(const SessionSignedIn(testUser))),
      userConfigApiProvider.overrideWithValue(FakeUserConfigApi()),
      ...homeSettingsOverrides(),
    ]);

    expect(tester.takeException(), isNull);
    expect(find.text('Molto piccoli'), findsOneWidget);
  });

  Future<FakeUserConfigApi> pumpSettings(WidgetTester tester) async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final configApi = FakeUserConfigApi();
    await pumpApp(tester, const Scaffold(body: SettingsScreen()),
        surfaceSize: const Size(1440, 2400),
        overrides: [
      sharedPreferencesProvider.overrideWithValue(prefs),
      accountAvailableProvider.overrideWithValue(false),
      clientInfoProvider.overrideWithValue(testClientInfo),
      sessionControllerProvider.overrideWith(
          () => FakeSessionController(const SessionSignedIn(testUser))),
      userConfigApiProvider.overrideWithValue(configApi),
      ...homeSettingsOverrides(),
    ]);
    await tester.pump();
    return configApi;
  }

  testWidgets('lingue: valori dal server, salvataggio completo',
      (tester) async {
    final configApi = await pumpSettings(tester);
    expect(find.text('Audio e sottotitoli'), findsNWidgets(2),
        reason: 'la voce della colonna e il titolo');
    expect(find.text('Italiano'), findsWidgets);

    await tester.tap(find.byKey(const Key('subtitle-mode')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Mai').last);
    await tester.pumpAndSettle();

    final (userId, saved) = configApi.saved.single;
    expect(userId, 'u1');
    expect(saved['SubtitleMode'], 'None');
    expect(saved['AudioLanguagePreference'], 'ita');
    expect(saved['HidePlayedInLatest'], isTrue,
        reason: 'gli altri campi restano');
  });

  testWidgets('lingue: errore di salvataggio, avviso e valore precedente',
      (tester) async {
    final configApi = await pumpSettings(tester);
    configApi.saveError = const ServerUnreachableException();

    await tester.tap(find.byKey(const Key('subtitle-mode')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Sempre').last);
    await tester.pumpAndSettle();

    expect(find.text('Impossibile salvare. Riprova.'), findsOneWidget);
    expect(
        tester
            .widget<DropdownButton<String>>(find.byKey(const Key('subtitle-mode')))
            .value,
        'Default',
        reason: 'torna al valore di prima');
    expect(configApi.saved, isEmpty);
  });

  group('LanguagePreferencesController', () {
    late FakeUserConfigApi configApi;
    late ProviderContainer container;

    setUp(() {
      configApi = FakeUserConfigApi();
      container = ProviderContainer.test(overrides: [
        userConfigApiProvider.overrideWithValue(configApi),
        sessionControllerProvider.overrideWith(
            () => FakeSessionController(const SessionSignedIn(testUser))),
      ]);
      container.listen(languagePreferencesProvider, (_, _) {});
    });

    test('salvataggi in fila; un errore non annulla una scelta successiva',
        () async {
      final initial = await container.read(languagePreferencesProvider.future);
      final modes = <String?>[];
      container.listen(languagePreferencesProvider,
          (_, next) => modes.add(next.value?.subtitleMode));
      final notifier = container.read(languagePreferencesProvider.notifier);
      configApi
        ..saveGate = Completer<void>()
        ..failSaves = 1;

      final first = notifier.save(initial.copyWith(subtitleMode: 'Always'));
      final second = notifier.save(initial.copyWith(subtitleMode: 'None'));
      configApi.saveGate!.complete();
      await expectLater(first, throwsStateError);
      await second;

      expect(modes, ['Always', 'None'],
          reason: 'la scelta più recente resta visibile');
      expect(configApi.saved.single.$2['SubtitleMode'], 'None');
    });

    test('errore sull\'ultima scelta: torna al valore salvato', () async {
      final initial = await container.read(languagePreferencesProvider.future);
      configApi.failSaves = 1;
      await expectLater(
          container
              .read(languagePreferencesProvider.notifier)
              .save(initial.copyWith(subtitleMode: 'Always')),
          throwsStateError);
      expect(container.read(languagePreferencesProvider).value?.subtitleMode,
          'Default');
    });

    test('prima di salvare rilegge la configurazione dal server', () async {
      final initial = await container.read(languagePreferencesProvider.future);
      // Modificata da un altro client dopo l'apertura delle impostazioni.
      configApi.config = {
        ...configApi.config,
        'HidePlayedInLatest': false,
        'EnableNextEpisodeAutoPlay': false,
      };
      await container
          .read(languagePreferencesProvider.notifier)
          .save(initial.copyWith(subtitleMode: 'Smart'));
      final saved = configApi.saved.single.$2;
      expect(saved['SubtitleMode'], 'Smart');
      expect(saved['HidePlayedInLatest'], isFalse);
      expect(saved['EnableNextEpisodeAutoPlay'], isFalse);
    });
  });

  testWidgets('lingue: la sezione resta caricata scorrendo la pagina',
      (tester) async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final configApi = FakeUserConfigApi();
    await pumpApp(tester, const Scaffold(body: SettingsScreen()),
        surfaceSize: const Size(1440, 300),
        overrides: [
      sharedPreferencesProvider.overrideWithValue(prefs),
      accountAvailableProvider.overrideWithValue(false),
      clientInfoProvider.overrideWithValue(testClientInfo),
      sessionControllerProvider.overrideWith(
          () => FakeSessionController(const SessionSignedIn(testUser))),
      userConfigApiProvider.overrideWithValue(configApi),
      ...homeSettingsOverrides(),
    ]);
    final scrollable = find.byType(Scrollable).first;
    for (var i = 0; i < 2; i++) {
      await tester.drag(scrollable, const Offset(0, -3000));
      await tester.pumpAndSettle();
      await tester.drag(scrollable, const Offset(0, 3000));
      await tester.pumpAndSettle();
    }
    await tester.drag(scrollable, const Offset(0, -3000));
    await tester.pumpAndSettle();
    expect(configApi.configurationCalls, 1);
  });

  testWidgets('sezione Discord: interruttori salvati e collegati tra loro',
      (tester) async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    await pumpApp(tester, const Scaffold(body: SettingsScreen()),
        surfaceSize: const Size(1440, 2400),
        overrides: [
      sharedPreferencesProvider.overrideWithValue(prefs),
      accountAvailableProvider.overrideWithValue(false),
      clientInfoProvider.overrideWithValue(testClientInfo),
      sessionControllerProvider.overrideWith(
          () => FakeSessionController(const SessionSignedIn(testUser))),
      userConfigApiProvider.overrideWithValue(FakeUserConfigApi()),
      ...homeSettingsOverrides(),
    ]);

    final enabled = find.byKey(const Key('discord-enabled'));
    final showTitle = find.byKey(const Key('discord-show-title'));
    final showPoster = find.byKey(const Key('discord-show-poster'));
    expect(find.text('Mostra su Discord cosa sto guardando'), findsOneWidget);

    await tester.ensureVisible(showPoster);
    await tester.tap(showPoster);
    await tester.pump();
    expect(prefs.getBool('discord.showPoster'), isFalse);

    await tester.tap(showTitle);
    await tester.pump();
    expect(prefs.getBool('discord.showTitle'), isFalse);
    // Senza titolo la locandina non si può attivare.
    expect(tester.widget<Switch>(showPoster).onChanged, isNull);

    await tester.tap(enabled);
    await tester.pump();
    expect(prefs.getBool('discord.enabled'), isFalse);
    expect(tester.widget<Switch>(showTitle).onChanged, isNull);
  });

  testWidgets('sezione Supporto: copia la diagnostica e apre i log',
      (tester) async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final copied = <String>[];
    tester.binding.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') {
        copied.add((call.arguments as Map)['text'] as String);
      }
      return null;
    });
    addTearDown(() => tester.binding.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, null));
    var opened = 0;

    await pumpApp(tester, const Scaffold(body: SettingsScreen()),
        surfaceSize: const Size(1440, 2400),
        overrides: [
      sharedPreferencesProvider.overrideWithValue(prefs),
      accountAvailableProvider.overrideWithValue(false),
      clientInfoProvider.overrideWithValue(testClientInfo),
      sessionControllerProvider.overrideWith(
          () => FakeSessionController(const SessionSignedIn(testUser))),
      userConfigApiProvider.overrideWithValue(FakeUserConfigApi()),
      ...homeSettingsOverrides(),
      collectDiagnosticsProvider.overrideWithValue(() async => 'DIAGNOSTICA'),
      openLogsFolderProvider.overrideWithValue(() async => opened++),
    ]);

    final copy = find.text('Copia diagnostica');
    await tester.ensureVisible(copy);
    await tester.tap(copy);
    await tester.pump();
    await tester.pump();
    expect(copied, ['DIAGNOSTICA']);
    expect(find.text('Diagnostica copiata negli appunti'), findsOneWidget);

    await tester.tap(find.text('Apri la cartella dei log'));
    await tester.pump();
    expect(opened, 1);
  });

  testWidgets('sezione Supporto: errore nel raccogliere la diagnostica',
      (tester) async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final warnings = <LogRecord>[];
    final sub = Logger.root.onRecord
        .where((r) => r.level >= Level.WARNING)
        .listen(warnings.add);
    addTearDown(sub.cancel);

    await pumpApp(tester, const Scaffold(body: SettingsScreen()),
        surfaceSize: const Size(1440, 2400),
        overrides: [
      sharedPreferencesProvider.overrideWithValue(prefs),
      accountAvailableProvider.overrideWithValue(false),
      clientInfoProvider.overrideWithValue(testClientInfo),
      sessionControllerProvider.overrideWith(
          () => FakeSessionController(const SessionSignedIn(testUser))),
      userConfigApiProvider.overrideWithValue(FakeUserConfigApi()),
      ...homeSettingsOverrides(),
      collectDiagnosticsProvider
          .overrideWithValue(() async => throw StateError('boom')),
    ]);

    final copy = find.text('Copia diagnostica');
    await tester.ensureVisible(copy);
    await tester.tap(copy);
    await tester.pump();
    await tester.pump();
    expect(find.text('Impossibile copiare la diagnostica.'), findsOneWidget);
    expect(find.text('Diagnostica copiata negli appunti'), findsNothing);
    expect(warnings, hasLength(1));
  });

  testWidgets('sezione Supporto: "Rimuovi dal menu" su Linux da un\'AppImage',
      (tester) async {
    var removed = 0;
    await pumpApp(tester, const Scaffold(body: SupportSection()), overrides: [
      hostPlatformProvider.overrideWithValue(HostPlatform.linux),
      appImagePathProvider.overrideWithValue('/home/u/WonderFlix.AppImage'),
      removeDesktopEntryProvider.overrideWithValue(() async => removed++),
    ]);

    expect(find.textContaining('Se riapri l\'AppImage'), findsOneWidget);
    await tester.tap(find.text('Rimuovi dal menu'));
    await tester.pump();
    await tester.pump();
    expect(removed, 1);
    expect(find.text('WonderFlix rimosso dal menu'), findsOneWidget);
  });

  testWidgets('sezione Supporto: errore nel rimuovere dal menu',
      (tester) async {
    final warnings = <LogRecord>[];
    final sub = Logger.root.onRecord
        .where((r) => r.level >= Level.WARNING)
        .listen(warnings.add);
    addTearDown(sub.cancel);
    await pumpApp(tester, const Scaffold(body: SupportSection()), overrides: [
      hostPlatformProvider.overrideWithValue(HostPlatform.linux),
      appImagePathProvider.overrideWithValue('/home/u/WonderFlix.AppImage'),
      removeDesktopEntryProvider
          .overrideWithValue(() async => throw StateError('boom')),
    ]);

    await tester.tap(find.text('Rimuovi dal menu'));
    await tester.pump();
    await tester.pump();
    expect(find.text('Impossibile rimuovere WonderFlix dal menu.'),
        findsOneWidget);
    expect(warnings, hasLength(1));
  });

  testWidgets('sezione Supporto: niente "Rimuovi dal menu" su Linux senza '
      'AppImage', (tester) async {
    await pumpApp(tester, const Scaffold(body: SupportSection()), overrides: [
      hostPlatformProvider.overrideWithValue(HostPlatform.linux),
      appImagePathProvider.overrideWithValue(null),
    ]);
    expect(find.text('Rimuovi dal menu'), findsNothing);
    expect(find.text('Copia diagnostica'), findsOneWidget);
  });

  testWidgets('sezione Supporto: niente "Rimuovi dal menu" fuori da Linux',
      (tester) async {
    await pumpApp(tester, const Scaffold(body: SupportSection()), overrides: [
      hostPlatformProvider.overrideWithValue(HostPlatform.windows),
      appImagePathProvider.overrideWithValue('C:\\WonderFlix.AppImage'),
    ]);
    expect(find.text('Rimuovi dal menu'), findsNothing);
    expect(find.text('Copia diagnostica'), findsOneWidget);
  });

  testWidgets('le sezioni sono nell\'ordine della decisione 1, ognuna col suo '
      'dove si salva', (tester) async {
    await pumpSettings(tester);
    await tester.pump();
    // Notifiche sta fuori: serve il push nel plugin.
    const ids = ['account', 'home', 'playback', 'subtitles', 'app', 'discord'];
    final tops = [
      for (final id in ids) tester.getTopLeft(find.byKey(_section(id))).dy,
    ];
    expect(tops, orderedEquals([...tops]..sort()));
    expect(tops.toSet(), hasLength(ids.length));
    expect(find.byKey(_section('support')), findsOneWidget);
    expect(find.byKey(_section('notifications')), findsNothing);
    expect(find.text('Questo PC'), findsNWidgets(3),
        reason: 'Riproduzione, App, Discord');
    expect(find.text('Il tuo account'), findsNWidgets(2),
        reason: 'Account, Home');
    expect(find.text('Il tuo account, in tutti i client Jellyfin'),
        findsOneWidget);
    expect(find.byType(HomeRowsEditor), findsOneWidget);
    // Le frasi sostituite dal "dove si salva" non ci sono più.
    expect(find.text('Vale per questo account su tutti i PC.'), findsNothing);
    expect(find.textContaining('Salvate sul server'), findsNothing);
  });

  testWidgets('la dimensione dei sottotitoli c\'è anche se le lingue non '
      'si leggono', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    await pumpApp(tester, const Scaffold(body: SettingsScreen()),
        surfaceSize: const Size(1440, 2400),
        overrides: [
      sharedPreferencesProvider.overrideWithValue(prefs),
      accountAvailableProvider.overrideWithValue(false),
      clientInfoProvider.overrideWithValue(testClientInfo),
      sessionControllerProvider.overrideWith(
          () => FakeSessionController(const SessionSignedIn(testUser))),
      userConfigApiProvider.overrideWithValue(
          FakeUserConfigApi()..loadError = const ServerUnreachableException()),
      ...homeSettingsOverrides(),
    ]);
    await tester.pump();
    await tester.pump();
    expect(find.text('Riprova'), findsOneWidget);
    expect(find.byKey(const Key('subtitle-mode')), findsNothing);
    expect(find.text('Dimensione dei sottotitoli'), findsOneWidget);
    expect(find.text('Solo su questo PC'), findsOneWidget);
    await tester.tap(find.text('Molto piccoli'));
    await tester.pump();
    expect(prefs.getDouble('player.subtitleScale'), 0.45);
  });

  testWidgets('a 360 px la dimensione dei sottotitoli è un menu leggibile, non '
      'cinque segmenti rimpiccioliti', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    await pumpApp(tester, const Scaffold(body: SettingsScreen()),
        surfaceSize: const Size(360, 3000),
        overrides: [
      sharedPreferencesProvider.overrideWithValue(prefs),
      accountAvailableProvider.overrideWithValue(false),
      clientInfoProvider.overrideWithValue(testClientInfo),
      sessionControllerProvider.overrideWith(
          () => FakeSessionController(const SessionSignedIn(testUser))),
      userConfigApiProvider.overrideWithValue(FakeUserConfigApi()),
      ...homeSettingsOverrides(),
    ]);
    await tester.pump();
    await tester.pump();

    final size = find.byKey(const Key('subtitle-size'));
    expect(size, findsOneWidget);
    expect(find.byType(SegmentedButton<double>), findsNothing);
    // Nessuna scala: il testo resta alla misura vera.
    expect(find.ancestor(of: size, matching: find.byType(FittedBox)),
        findsNothing);
    final row = find.ancestor(of: size, matching: find.byType(SettingsRow));
    final rowWidth = tester.getSize(row.first).width;
    expect(tester.getSize(size).width, closeTo(rowWidth - 28 - 20, 1),
        reason: 'riempie la riga (meno il riquadro del menu)');
    await tester.ensureVisible(size);
    await tester.pumpAndSettle();
    await tester.tap(size);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Grandi').last);
    await tester.pumpAndSettle();
    expect(prefs.getDouble('player.subtitleScale'), 1.0);
    expect(find.text('Solo su questo PC'), findsOneWidget);
  });

  testWidgets('Discord: titolo e locandina sono rientrati sotto la prima voce',
      (tester) async {
    await pumpSettings(tester);
    await tester.pump();
    double dx(String label) => tester.getTopLeft(find.text(label)).dx;
    expect(dx('Mostra il titolo') - dx('Mostra su Discord cosa sto guardando'),
        20);
    expect(dx('Mostra la locandina'), dx('Mostra il titolo'));
  });

  testWidgets('in una finestra larga le sezioni non vanno oltre i 1040 px, a '
      'sinistra', (tester) async {
    await pumpSettings(tester);
    await tester.pump();
    // Le sezioni stanno in una colonna che le allarga a tutta la pagina
    // (1440 - 2 * 32): il tetto vale solo se la sezione non è allargata.
    final list = find.byType(HomeRowsEditor);
    expect(tester.getSize(list).width, settingsContentMaxWidth);
    expect(tester.getTopLeft(list).dx, SettingsRail.width + 32,
        reason: 'a sinistra, come il resto');
    // Lo stesso per le sezioni accanto.
    final lists = find.byType(AdminList);
    expect(lists, findsWidgets);
    for (final list in tester.widgetList(lists)) {
      final size = tester.getSize(find.byWidget(list));
      expect(size.width, lessThanOrEqualTo(settingsContentMaxWidth));
      expect(tester.getTopLeft(find.byWidget(list)).dx, SettingsRail.width + 32);
    }
  });

  testWidgets('section=home scorre fino alla sezione Home', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    await pumpApp(tester, const Scaffold(body: SettingsScreen(section: 'home')),
        surfaceSize: const Size(1440, 600),
        overrides: [
          sharedPreferencesProvider.overrideWithValue(prefs),
          accountAvailableProvider.overrideWithValue(false),
          clientInfoProvider.overrideWithValue(testClientInfo),
          sessionControllerProvider.overrideWith(
              () => FakeSessionController(const SessionSignedIn(testUser))),
          userConfigApiProvider.overrideWithValue(FakeUserConfigApi()),
          ...homeSettingsOverrides(),
        ]);
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(_pageScroll(tester).position.pixels, greaterThan(0));
    expect(tester.getTopLeft(find.byKey(_section('home'))).dy,
        inInclusiveRange(0, 600));
  });

  testWidgets('su Android mobile nasconde opzioni desktop e usa testi dispositivo',
      (tester) async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    await pumpApp(tester, const Scaffold(body: SettingsScreen()),
        surfaceSize: const Size(1440, 2400),
        overrides: [
          sharedPreferencesProvider.overrideWithValue(prefs),
          hostPlatformProvider.overrideWithValue(HostPlatform.android),
          accountAvailableProvider.overrideWithValue(false),
          clientInfoProvider.overrideWithValue(testClientInfo),
          sessionControllerProvider.overrideWith(
              () => FakeSessionController(const SessionSignedIn(testUser))),
          userConfigApiProvider.overrideWithValue(FakeUserConfigApi()),
          ...homeSettingsOverrides(),
        ]);
    await tester.pump();

    expect(find.byKey(_section('discord')), findsNothing);
    expect(find.byKey(const ValueKey('settings-nav-discord')), findsNothing);
    expect(find.text('Decodifica hardware'), findsNothing);
    expect(find.text('Apri la cartella dei log'), findsNothing);
    expect(find.text('Copia diagnostica'), findsOneWidget);
    expect(find.text('Questo dispositivo'), findsNWidgets(2),
        reason: 'Riproduzione e App');
    expect(find.text('Questo PC'), findsNothing);
    expect(find.byIcon(LucideIcons.smartphone), findsNWidgets(2));
    expect(find.byIcon(LucideIcons.monitor), findsNothing);
    expect(find.text('Solo su questo dispositivo'), findsOneWidget);
    expect(find.text('Solo su questo PC'), findsNothing);
  });

  for (final platform in [HostPlatform.androidTv, HostPlatform.web]) {
    testWidgets(
        'SettingsSectionTitle su ${platform.name} mostra dispositivo e monitor',
        (tester) async {
      await pumpApp(
          tester,
          const Scaffold(
              body: SettingsSectionTitle(
                  title: 'Riproduzione', scope: SettingsScope.device)),
          overrides: [hostPlatformProvider.overrideWithValue(platform)]);

      expect(find.text('Questo dispositivo'), findsOneWidget);
      expect(find.byIcon(LucideIcons.monitor), findsOneWidget);
    });
  }
}
