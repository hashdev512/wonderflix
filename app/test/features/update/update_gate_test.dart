import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:wonderflix/app/motion.dart';
import 'package:wonderflix/app/shell_bottom_bar.dart';
import 'package:wonderflix/app/theme.dart';
import 'package:wonderflix/core/platform/host_platform.dart';
import 'package:wonderflix/core/platform/tv_provider.dart';
import 'package:wonderflix/features/player/player_active.dart';
import 'package:wonderflix/features/update/mandatory_update_screen.dart';
import 'package:wonderflix/features/update/update_banner.dart';
import 'package:wonderflix/features/update/update_controller.dart';
import 'package:wonderflix/features/update/update_gate.dart';
import 'package:wonderflix/l10n/gen/app_localizations.dart';
import 'package:wonderflix/ui/form_factor.dart';

import '../../support/pump_app.dart';
import '../../support/update_fakes.dart';

void main() {
  late FakeUpdateController controller;

  Future<ProviderContainer> pumpGate(WidgetTester tester, UpdateState state,
      {MotionLevel motion = MotionLevel.reduced}) async {
    controller = FakeUpdateController(state);
    await pumpApp(tester, const UpdateGate(child: Text('app')),
        motion: motion,
        overrides: [updateControllerProvider.overrideWith(() => controller)]);
    return ProviderScope.containerOf(tester.element(find.text('app')));
  }

  /// `playerActiveProvider` aggiorna lo stato in un microtask: il primo `pump`
  /// lo esegue, il secondo ricostruisce con il nuovo valore.
  Future<void> pumpPlayerState(WidgetTester tester) async {
    await tester.pump();
    await tester.pump();
  }

  final installer = File('setup.exe');

  testWidgets('nessun aggiornamento: solo l\'app', (tester) async {
    await pumpGate(tester, const UpdateState());
    expect(find.text('app'), findsOneWidget);
    expect(find.text('Riavvia ora'), findsNothing);
  });

  testWidgets('download in corso (facoltativo): ancora niente barra',
      (tester) async {
    await pumpGate(tester, UpdateState(release: testRelease(), progress: 0.3));
    expect(find.text('Riavvia ora'), findsNothing);
  });

  testWidgets('pronto: barra con novità, "Riavvia ora" e "Più tardi"',
      (tester) async {
    await pumpGate(
        tester, UpdateState(release: testRelease(), installer: installer));
    expect(find.text('Aggiornamento pronto: WonderFlix 0.2.0'), findsOneWidget);
    expect(find.text('Più veloce'), findsNothing);

    await tester.tap(find.text('Novità'));
    await tester.pump();
    expect(find.text('Più veloce'), findsOneWidget);

    await tester.tap(find.text('Riavvia ora'));
    await tester.pump();
    expect(controller.installs, 1);

    await tester.tap(find.text('Più tardi'));
    await tester.pump();
    // La barra scende in dissolvenza (`fast` con le animazioni ridotte):
    // sparisce a dissolvenza finita.
    await tester.pumpAndSettle();
    expect(find.text('Riavvia ora'), findsNothing);
    expect(find.text('app'), findsOneWidget);
  });

  testWidgets('la barra che scende non riceve più clic', (tester) async {
    await pumpGate(
        tester, UpdateState(release: testRelease(), installer: installer));
    await tester.tap(find.text('Più tardi'));
    await tester.pump(const Duration(milliseconds: 50));
    expect(find.text('Riavvia ora'), findsOneWidget, reason: 'sta sfumando');
    await tester.tap(find.text('Riavvia ora'), warnIfMissed: false);
    await tester.pumpAndSettle();
    expect(controller.installs, 0);
  });

  testWidgets('la schermata bloccante che sfuma lascia i clic all\'app',
      (tester) async {
    controller = FakeUpdateController(UpdateState(
        release: testRelease(minVersion: '0.2.0'),
        mandatory: true,
        progress: 0.4));
    var taps = 0;
    await pumpApp(
        tester,
        UpdateGate(
            child: Center(
                child: TextButton(
                    onPressed: () => taps++, child: const Text('app')))),
        overrides: [updateControllerProvider.overrideWith(() => controller)]);
    expect(find.text('Aggiornamento necessario'), findsOneWidget);

    controller.emit(const UpdateState());
    await tester.pump(const Duration(milliseconds: 50));
    expect(find.text('Aggiornamento necessario'), findsOneWidget,
        reason: 'sta sfumando');
    await tester.tap(find.text('app'), warnIfMissed: false);
    await tester.pumpAndSettle();
    expect(taps, 1);
  });

  testWidgets('completa: a download finito la barra sale dal basso',
      (tester) async {
    await pumpGate(tester, UpdateState(release: testRelease(), progress: 0.3),
        motion: MotionLevel.full);
    controller.emit(UpdateState(release: testRelease(), installer: installer));
    await tester.pump();
    Offset slide() => tester
        .widget<SlideTransition>(find
            .ancestor(
                of: find.text('Riavvia ora'),
                matching: find.byType(SlideTransition))
            .first)
        .position
        .value;
    expect(slide().dy, greaterThan(0));
    await tester.pumpAndSettle();
    expect(slide(), Offset.zero);
  });

  testWidgets('mai durante la riproduzione: la barra compare alla fine',
      (tester) async {
    final container = await pumpGate(
        tester, UpdateState(release: testRelease(), installer: installer));
    container.read(playerActiveProvider.notifier).enter();
    await pumpPlayerState(tester);
    // La barra già visibile scende in dissolvenza: sparisce a fine uscita.
    await tester.pumpAndSettle();
    expect(find.text('Riavvia ora'), findsNothing);

    container.read(playerActiveProvider.notifier).leave();
    await pumpPlayerState(tester);
    expect(find.text('Riavvia ora'), findsOneWidget);
  });

  testWidgets('obbligatorio in download: schermata bloccante con avanzamento',
      (tester) async {
    await pumpGate(
        tester,
        UpdateState(
            release: testRelease(minVersion: '0.2.0'),
            mandatory: true,
            progress: 0.4));
    expect(find.text('Aggiornamento necessario'), findsOneWidget);
    expect(find.text('Download in corso… 40%'), findsOneWidget);
    expect(find.text('Più veloce'), findsOneWidget);
    // FilledButton.icon crea una sottoclasse: find.byType non la trova.
    final button = tester.widget<FilledButton>(find.ancestor(
        of: find.text('Aggiorna ora'),
        matching: find.byWidgetPredicate((w) => w is FilledButton)));
    expect(button.onPressed, isNull);
    // L'app sotto non riceve clic.
    expect(
        tester.widget<IgnorePointer>(find.ancestor(
            of: find.text('app'), matching: find.byType(IgnorePointer)).first).ignoring,
        isTrue);
  });

  for (final progress in [null, 0.0]) {
    testWidgets('obbligatorio con avanzamento $progress: barra indeterminata, '
        'niente 0%', (tester) async {
      await pumpGate(
          tester,
          UpdateState(
              release: testRelease(minVersion: '0.2.0'),
              mandatory: true,
              progress: progress));
      expect(find.text('Download in corso…'), findsOneWidget);
      expect(find.textContaining('%'), findsNothing);
      expect(
          tester
              .widget<LinearProgressIndicator>(
                  find.byType(LinearProgressIndicator))
              .value,
          isNull);
    });
  }

  testWidgets('obbligatorio pronto: "Aggiorna ora" installa', (tester) async {
    await pumpGate(
        tester,
        UpdateState(
            release: testRelease(minVersion: '0.2.0'),
            mandatory: true,
            installer: installer));
    await tester.tap(find.text('Aggiorna ora'));
    await tester.pump();
    expect(controller.installs, 1);
  });

  testWidgets('obbligatorio pronto: Invio installa (pulsante già a fuoco)',
      (tester) async {
    await pumpGate(
        tester,
        UpdateState(
            release: testRelease(minVersion: '0.2.0'),
            mandatory: true,
            installer: installer));
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    expect(controller.installs, 1);
  });

  testWidgets('obbligatorio: a download finito Invio installa', (tester) async {
    final release = testRelease(minVersion: '0.2.0');
    await pumpGate(
        tester, UpdateState(release: release, mandatory: true, progress: 0.5));
    controller.emit(
        UpdateState(release: release, mandatory: true, installer: installer));
    await tester.pump();
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    expect(controller.installs, 1);
  });

  testWidgets('obbligatorio fallito: messaggio e "Riprova"', (tester) async {
    await pumpGate(
        tester,
        UpdateState(
            release: testRelease(minVersion: '0.2.0'),
            mandatory: true,
            failed: true));
    expect(find.text('Download non riuscito. Controlla la connessione e riprova.'),
        findsOneWidget);
    await tester.tap(find.text('Riprova'));
    await tester.pump();
    expect(controller.retries, 1);
  });

  testWidgets('manuale (AppImage non scrivibile): la barra apre la pagina '
      'della release', (tester) async {
    await pumpGate(tester, UpdateState(release: testRelease(), manual: true));
    expect(find.text('Aggiornamento disponibile: WonderFlix 0.2.0'),
        findsOneWidget);
    expect(find.text('Riavvia ora'), findsNothing);
    await tester.tap(find.text('Apri la pagina della release'));
    await tester.pump();
    expect(controller.pageOpens, 1);
    expect(controller.installs, 0);
  });

  testWidgets('manuale e obbligatorio: la schermata apre la pagina della '
      'release', (tester) async {
    await pumpGate(
        tester,
        UpdateState(
            release: testRelease(minVersion: '0.2.0'),
            mandatory: true,
            manual: true));
    expect(find.text('Aggiornamento necessario'), findsOneWidget);
    expect(find.text('Aggiorna ora'), findsNothing);
    expect(find.byType(LinearProgressIndicator), findsNothing);
    expect(find.textContaining('dalla pagina della release'), findsOneWidget);
    // Già a fuoco: Invio la apre.
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    expect(controller.pageOpens, 1);
    await tester.tap(find.text('Apri la pagina della release'));
    await tester.pump();
    expect(controller.pageOpens, 2);
    expect(controller.installs, 0);
  });

  testWidgets('obbligatorio fallito su Linux: anche la pagina della release',
      (tester) async {
    controller = FakeUpdateController(UpdateState(
        release: testRelease(minVersion: '0.2.0'),
        mandatory: true,
        failed: true));
    await pumpApp(tester, const UpdateGate(child: Text('app')), overrides: [
      updateControllerProvider.overrideWith(() => controller),
      hostPlatformProvider.overrideWithValue(HostPlatform.linux),
    ]);
    expect(find.text('Riprova'), findsOneWidget);
    await tester.tap(find.text('Apri la pagina della release'));
    await tester.pump();
    expect(controller.pageOpens, 1);
    await tester.tap(find.text('Riprova'));
    await tester.pump();
    expect(controller.retries, 1);
  });

  testWidgets('obbligatorio fallito su Windows: solo "Riprova"',
      (tester) async {
    await pumpGate(
        tester,
        UpdateState(
            release: testRelease(minVersion: '0.2.0'),
            mandatory: true,
            failed: true));
    expect(find.text('Riprova'), findsOneWidget);
    expect(find.text('Apri la pagina della release'), findsNothing);
  });

  testWidgets('obbligatorio durante la riproduzione: arriva alla fine del video',
      (tester) async {
    final container = await pumpGate(tester, const UpdateState());
    container.read(playerActiveProvider.notifier).enter();
    await pumpPlayerState(tester);
    controller.emit(UpdateState(
        release: testRelease(minVersion: '0.2.0'),
        mandatory: true,
        installer: installer));
    await tester.pump();
    expect(find.text('Aggiornamento necessario'), findsNothing);

    container.read(playerActiveProvider.notifier).leave();
    await pumpPlayerState(tester);
    expect(find.text('Aggiornamento necessario'), findsOneWidget);
  });

  /// Come in `app.dart`: `UpdateGate` nel `builder` di `MaterialApp.router`,
  /// sopra il `Navigator` (niente `Overlay`).
  Future<void> pumpRouterGate(WidgetTester tester, UpdateState state) async {
    controller = FakeUpdateController(state);
    final router = GoRouter(routes: [
      GoRoute(path: '/', builder: (c, s) => const Text('app')),
    ]);
    addTearDown(router.dispose);
    await tester.binding.setSurfaceSize(const Size(1440, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(ProviderScope(
      overrides: [updateControllerProvider.overrideWith(() => controller)],
      child: MaterialApp.router(
        theme: buildWonderflixTheme(),
        locale: const Locale('it'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        routerConfig: router,
        builder: (context, child) => UpdateGate(child: child!),
      ),
    ));
    await tester.pump();
  }

  testWidgets('nel builder di MaterialApp.router: barra funzionante',
      (tester) async {
    await pumpRouterGate(
        tester, UpdateState(release: testRelease(), installer: installer));
    expect(find.text('app'), findsOneWidget);
    expect(find.text('Aggiornamento pronto: WonderFlix 0.2.0'), findsOneWidget);

    await tester.tap(find.text('Novità'));
    await tester.pump();
    expect(find.text('Più veloce'), findsOneWidget);

    await tester.tap(find.text('Riavvia ora'));
    await tester.pump();
    expect(controller.installs, 1);

    await tester.tap(find.text('Più tardi'));
    await tester.pump();
    // La barra scende in dissolvenza (`fast` con le animazioni ridotte):
    // sparisce a dissolvenza finita.
    await tester.pumpAndSettle();
    expect(find.text('Riavvia ora'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('nel builder di MaterialApp.router: schermata bloccante',
      (tester) async {
    await pumpRouterGate(
        tester,
        UpdateState(
            release: testRelease(minVersion: '0.2.0'),
            mandatory: true,
            installer: installer));
    expect(find.text('Aggiornamento necessario'), findsOneWidget);
    expect(find.text('Più veloce'), findsOneWidget);

    await tester.tap(find.text('Aggiorna ora'));
    await tester.pump();
    expect(controller.installs, 1);

    controller.emit(UpdateState(
        release: testRelease(minVersion: '0.2.0'),
        mandatory: true,
        failed: true));
    await tester.pump();
    await tester.tap(find.text('Riprova'));
    await tester.pump();
    expect(controller.retries, 1);
    expect(tester.takeException(), isNull);
  });

  group('TV', () {
    var exits = 0;
    const reinstall = 'Se l\'aggiornamento non va, disinstalla WonderFlix e '
        'reinstallalo con Downloader (codice 8025402).';
    final mandatory = testRelease(minVersion: '0.2.0');

    /// Il gate sopra un'app che ha già il focus (come la Home della TV).
    Future<void> pumpTvGate(WidgetTester tester, UpdateState state) async {
      controller = FakeUpdateController(state);
      await pumpApp(
          tester,
          UpdateGate(
              child: TextButton(
                  autofocus: true, onPressed: () {}, child: const Text('app'))),
          tv: true,
          overrides: [updateControllerProvider.overrideWith(() => controller)]);
      await tester.pump();
    }

    bool focused(WidgetTester tester, String label) =>
        Focus.of(tester.element(find.text(label))).hasFocus;

    testWidgets('a download finito "Aggiorna ora" prende il focus dall\'app',
        (tester) async {
      await pumpTvGate(tester, const UpdateState());
      expect(focused(tester, 'app'), isTrue);
      controller.emit(UpdateState(
          release: mandatory, mandatory: true, installer: installer));
      await tester.pump();
      await tester.pump();
      expect(focused(tester, 'Aggiorna ora'), isTrue);
      expect(find.text(reinstall), findsOneWidget);
    });

    testWidgets('download fallito: "Riprova" a fuoco', (tester) async {
      await pumpTvGate(tester, const UpdateState());
      controller.emit(
          UpdateState(release: mandatory, mandatory: true, failed: true));
      await tester.pump();
      await tester.pump();
      expect(focused(tester, 'Riprova'), isTrue);
    });

    testWidgets('permesso necessario: il testo anche qui', (tester) async {
      await pumpTvGate(
          tester,
          UpdateState(
              release: mandatory,
              mandatory: true,
              installer: installer,
              installPermissionNeeded: true));
      expect(find.textContaining('Installa app sconosciute'), findsOneWidget);
      expect(focused(tester, 'Aggiorna ora'), isTrue);
    });

    /// Come in `app.dart`: il gate nel builder, sopra il router.
    Future<GoRouter> pumpBackGate(WidgetTester tester, UpdateState state,
        {bool tv = true}) async {
      controller = FakeUpdateController(state);
      exits = 0;
      final router = GoRouter(initialLocation: '/a', routes: [
        GoRoute(path: '/a', builder: (c, s) => const Text('a')),
        GoRoute(path: '/b', builder: (c, s) => const Text('b')),
      ]);
      addTearDown(router.dispose);
      await tester.pumpWidget(ProviderScope(
        overrides: [updateControllerProvider.overrideWith(() => controller)],
        child: MaterialApp.router(
          theme: buildWonderflixTheme(),
          locale: const Locale('it'),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          routerConfig: router,
          builder: (context, child) => FormFactorScope(
              tv: tv,
              child: UpdateGate(onExit: () => exits++, child: child!)),
        ),
      ));
      await tester.pump();
      unawaited(router.push('/b'));
      await tester.pumpAndSettle();
      return router;
    }

    String location(GoRouter r) =>
        r.routerDelegate.currentConfiguration.last.matchedLocation;

    testWidgets('Indietro sulla schermata obbligatoria esce senza muovere '
        'l\'app', (tester) async {
      final r = await pumpBackGate(tester,
          UpdateState(release: mandatory, mandatory: true, installer: installer));
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(location(r), '/b');
      expect(exits, 1);
    });

    testWidgets('senza schermata obbligatoria Indietro torna indietro',
        (tester) async {
      final r = await pumpBackGate(tester, const UpdateState());
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(location(r), '/a');
      expect(exits, 0);
    });

    testWidgets('fuori dalla TV Indietro non cambia', (tester) async {
      final r = await pumpBackGate(tester,
          UpdateState(release: mandatory, mandatory: true, installer: installer),
          tv: false);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(location(r), '/a');
      expect(exits, 0);
    });

    testWidgets('fuori dalla TV niente riga di Downloader', (tester) async {
      await pumpGate(tester,
          UpdateState(release: mandatory, mandatory: true, installer: installer));
      expect(find.textContaining('Downloader'), findsNothing);
    });
  });

  group('Android mobile', () {
    final mandatory = testRelease(minVersion: '0.2.0');

    Future<void> pumpAndroidGate(
      WidgetTester tester,
      UpdateState state, {
      Size surfaceSize = const Size(1440, 900),
      bool touch = false,
      EdgeInsets padding = EdgeInsets.zero,
      EdgeInsets viewInsets = EdgeInsets.zero,
    }) async {
      controller = FakeUpdateController(state);
      await pumpApp(
        tester,
        Builder(
          builder: (context) => MediaQuery(
            data: MediaQuery.of(context)
                .copyWith(padding: padding, viewInsets: viewInsets),
            child: const UpdateGate(child: Text('app')),
          ),
        ),
        surfaceSize: surfaceSize,
        touch: touch,
        overrides: [
          updateControllerProvider.overrideWith(() => controller),
          hostPlatformProvider.overrideWithValue(HostPlatform.android),
          androidTvProvider.overrideWithValue(false),
        ],
      );
    }

    testWidgets('barra facoltativa pronta: "Aggiorna ora" con icona download',
        (tester) async {
      await pumpAndroidGate(
          tester, UpdateState(release: testRelease(), installer: installer));

      final button = find.ancestor(
          of: find.text('Aggiorna ora'),
          matching: find.byWidgetPredicate((w) => w is FilledButton));
      expect(button, findsOneWidget);
      expect(
          find.descendant(
              of: button, matching: find.byIcon(LucideIcons.download)),
          findsOneWidget);
      expect(find.text('Riavvia ora'), findsNothing);
      expect(find.byIcon(LucideIcons.rotateCw), findsNothing);

      await tester.tap(button);
      await tester.pump();
      expect(controller.installs, 1);
    });

    testWidgets('barra facoltativa con permesso mancante: mostra l\'avviso',
        (tester) async {
      await pumpAndroidGate(
          tester,
          UpdateState(
              release: testRelease(),
              installer: installer,
              installPermissionNeeded: true));

      expect(find.textContaining('Installa app sconosciute'), findsOneWidget);
    });

    testWidgets('schermo compatto senza tastiera: barra sopra bottom bar',
        (tester) async {
      await pumpAndroidGate(
        tester,
        UpdateState(release: testRelease(), installer: installer),
        surfaceSize: const Size(390, 844),
        touch: true,
        padding: const EdgeInsets.only(bottom: 20),
        viewInsets: EdgeInsets.zero,
      );

      final positioned = tester.widget<Positioned>(find
          .ancestor(
              of: find.byType(UpdateBanner), matching: find.byType(Positioned))
          .first);
      expect(positioned.bottom, shellBottomBarHeight + 20 + 12);
    });

    testWidgets('schermo compatto con tastiera: barra sopra la tastiera',
        (tester) async {
      await pumpAndroidGate(
        tester,
        UpdateState(release: testRelease(), installer: installer),
        surfaceSize: const Size(390, 844),
        touch: true,
        padding: const EdgeInsets.only(bottom: 20),
        viewInsets: const EdgeInsets.only(bottom: 300),
      );

      final positioned = tester.widget<Positioned>(find
          .ancestor(
              of: find.byType(UpdateBanner), matching: find.byType(Positioned))
          .first);
      expect(positioned.bottom, 20 + 24);
    });

    testWidgets('schermata obbligatoria: SafeArea e avviso APK senza Downloader',
        (tester) async {
      await pumpAndroidGate(
          tester,
          UpdateState(
              release: mandatory, mandatory: true, installer: installer));

      final scroll = find.descendant(
          of: find.byType(MandatoryUpdateScreen),
          matching: find.byType(SingleChildScrollView));
      expect(
          find.ancestor(of: scroll.first, matching: find.byType(SafeArea)),
          findsOneWidget);
      expect(
          find.text(
              'Se l\'aggiornamento non va, disinstalla WonderFlix e scarica l\'ultimo APK.'),
          findsOneWidget);
      expect(find.textContaining('Downloader'), findsNothing);
    });

    testWidgets('obbligatorio fallito: "Riprova" e "Apri la pagina della release"',
        (tester) async {
      await pumpAndroidGate(tester,
          UpdateState(release: mandatory, mandatory: true, failed: true));

      expect(find.text('Riprova'), findsOneWidget);
      await tester.tap(find.text('Apri la pagina della release'));
      await tester.pump();
      expect(controller.pageOpens, 1);
    });

    testWidgets('Indietro sulla schermata obbligatoria esce senza muovere l\'app',
        (tester) async {
      controller = FakeUpdateController(
          UpdateState(release: mandatory, mandatory: true, installer: installer));
      var exits = 0;
      final router = GoRouter(initialLocation: '/a', routes: [
        GoRoute(path: '/a', builder: (c, s) => const Text('a')),
        GoRoute(path: '/b', builder: (c, s) => const Text('b')),
      ]);
      addTearDown(router.dispose);
      await tester.pumpWidget(ProviderScope(
        overrides: [
          updateControllerProvider.overrideWith(() => controller),
          hostPlatformProvider.overrideWithValue(HostPlatform.android),
          androidTvProvider.overrideWithValue(false),
        ],
        child: MaterialApp.router(
          theme: buildWonderflixTheme(),
          locale: const Locale('it'),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          routerConfig: router,
          builder: (context, child) => FormFactorScope(
              tv: false,
              touchOverride: true,
              child: UpdateGate(onExit: () => exits++, child: child!)),
        ),
      ));
      await tester.pump();
      unawaited(router.push('/b'));
      await tester.pumpAndSettle();

      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(
          router.routerDelegate.currentConfiguration.last.matchedLocation,
          '/b');
      expect(exits, 1);
    });
  });

  group('note localizzate in MandatoryUpdateScreen', () {
    final bilingual = testRelease(
      minVersion: '0.2.0',
      localizedNotes: const {
        'en': "## What's new\n- Faster",
        'it': '## Novità\n- Più veloce',
      },
    );

    testWidgets('mostra solo le note della lingua attiva', (tester) async {
      await pumpApp(
        tester,
        MandatoryUpdateScreen(
          update: UpdateState(
            release: bilingual,
            mandatory: true,
            installer: installer,
          ),
          onInstall: () {},
          onRetry: () {},
          onOpenReleasePage: () {},
        ),
        locale: const Locale('en'),
      );
      expect(find.text('Update required'), findsOneWidget);
      expect(find.text('Faster'), findsOneWidget);
      expect(find.text('Più veloce'), findsNothing);

      await pumpApp(
        tester,
        MandatoryUpdateScreen(
          update: UpdateState(
            release: bilingual,
            mandatory: true,
            installer: installer,
          ),
          onInstall: () {},
          onRetry: () {},
          onOpenReleasePage: () {},
        ),
        locale: const Locale('it'),
      );
      expect(find.text('Aggiornamento necessario'), findsOneWidget);
      expect(find.text('Più veloce'), findsOneWidget);
      expect(find.text('Faster'), findsNothing);
    });

    testWidgets('aggiorna le note quando cambia la lingua', (tester) async {
      final locale = ValueNotifier(const Locale('en'));
      addTearDown(locale.dispose);
      await tester.pumpWidget(
        ValueListenableBuilder<Locale>(
          valueListenable: locale,
          builder: (context, currentLocale, _) => MaterialApp(
            theme: buildWonderflixTheme(),
            locale: currentLocale,
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            builder: (context, child) =>
                FormFactorScope(tv: false, child: child!),
            home: MandatoryUpdateScreen(
              update: UpdateState(
                release: bilingual,
                mandatory: true,
                installer: installer,
              ),
              onInstall: () {},
              onRetry: () {},
              onOpenReleasePage: () {},
            ),
          ),
        ),
      );
      await tester.pump();
      expect(find.text('Faster'), findsOneWidget);
      expect(find.text('Più veloce'), findsNothing);

      locale.value = const Locale('it');
      await tester.pump();
      expect(find.text('Più veloce'), findsOneWidget);
      expect(find.text('Faster'), findsNothing);
    });
  });
}
