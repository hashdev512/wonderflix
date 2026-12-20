import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:wonderflix/app/app_shell.dart';
import 'package:wonderflix/app/navigation.dart';
import 'package:wonderflix/app/providers.dart';
import 'package:wonderflix/app/tv_back.dart';
import 'package:wonderflix/core/jellyfin/item_models.dart';
import 'package:wonderflix/core/platform/host_platform.dart';
import 'package:wonderflix/core/trailers/trailers_api.dart';
import 'package:wonderflix/features/auth/session_controller.dart';
import 'package:wonderflix/features/library/library_providers.dart';
import 'package:wonderflix/features/player/playback_service.dart';
import 'package:wonderflix/features/player/player_providers.dart';
import 'package:wonderflix/features/player/player_screen.dart';
import 'package:wonderflix/features/player/player_settings.dart';
import 'package:wonderflix/features/player/player_volume.dart';
import 'package:wonderflix/features/trailer/trailer_screen.dart';
import 'package:wonderflix/features/update/update_gate.dart';
import 'package:wonderflix/features/watch_party/watch_party_directory.dart';
import 'package:wonderflix/features/watch_party/watch_party_providers.dart';
import 'package:wonderflix/l10n/gen/app_localizations.dart';
import 'package:wonderflix/ui/shell_side_panel.dart';

import '../support/fake_session_controller.dart';
import '../support/library_fakes.dart';
import '../support/playback_fakes.dart';
import '../support/pump_app.dart';
import '../support/test_data.dart';
import '../support/trailer_fakes.dart';
import '../support/watch_party_fakes.dart';

const _phone = Size(390, 844);
const _tablet = Size(768, 1024);

void main() {
  final l = lookupAppLocalizations(const Locale('it'));

  Future<void> back(WidgetTester tester) async {
    await tester.binding.handlePopRoute();
    await tester.pump();
  }

  Future<void> unmount(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 3));
  }

  group('PlayerScreen su Android mobile', () {
    late FakeVideoEngine engine;
    late FakePlayerWindow window;

    setUp(() {
      engine = FakeVideoEngine()..engineTracks = testEngineTracks;
      window = FakePlayerWindow();
    });

    Future<void> pumpPlayer(
      WidgetTester tester, {
      required Size surfaceSize,
    }) async {
      final playback = FakePlaybackApi();
      final library = FakeLibraryApi()
        ..itemsById['e4'] = testItem(
          id: 'e4',
          name: 'Pilot',
          kind: ItemKind.episode,
          seriesName: 'Breaking Bad',
          seriesId: 's1',
          index: 4,
          seasonIndex: 1,
        );
      final router = GoRouter(
        routes: [
          GoRoute(
            path: '/',
            builder: (context, state) => const Scaffold(body: Text('home')),
          ),
          GoRoute(
            path: '/play/:id',
            builder: (context, state) => PlayerScreen(
              args: (
                itemId: state.pathParameters['id']!,
                start: playerStartFrom(state.uri),
                party: null,
              ),
              origin: PlayerOrigin.detail,
            ),
          ),
        ],
      );
      await pumpAppRouter(
        tester,
        router,
        surfaceSize: surfaceSize,
        touch: true,
        overrides: [
          hostPlatformProvider.overrideWithValue(HostPlatform.android),
          libraryApiProvider.overrideWithValue(library),
          playbackApiProvider.overrideWithValue(playback),
          playbackServiceProvider.overrideWithValue(
            PlaybackService(
              api: playback,
              serverUrl: testServerUrl,
              authorization: () => 'MediaBrowser Token="t1"',
            ),
          ),
          videoEngineFactoryProvider.overrideWithValue(() => engine),
          playerWindowProvider.overrideWithValue(window),
          mediaSessionProvider.overrideWithValue(FakeMediaSession()),
          playerSettingsProvider.overrideWith(
            () => FakePlayerSettings(const PlayerSettings()),
          ),
          playerVolumeProvider.overrideWith(() => FakePlayerVolume(100)),
          sessionControllerProvider.overrideWith(
            () => FakeSessionController(const SessionSignedIn(testUser)),
          ),
        ],
      );
      unawaited(router.push('/play/e4'));
      await tester.pumpAndSettle();
    }

    testWidgets(
      'telefono: un solo Indietro esce direttamente alla home e ripristina '
      'schermo intero e orientamento',
      (tester) async {
        await pumpPlayer(tester, surfaceSize: _phone);
        expect(window.fullScreenCalls, [true]);
        expect(window.orientationCalls, ['lock']);

        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();

        expect(find.text('home'), findsOneWidget);
        expect(window.fullScreenCalls, [true, false]);
        expect(window.orientationCalls, ['lock', 'unlock']);
        await unmount(tester);
      },
    );

    testWidgets(
      'telefono: con un pannello aperto il primo Indietro chiude il pannello, '
      'il secondo esce alla home',
      (tester) async {
        await pumpPlayer(tester, surfaceSize: _phone);
        await tester.tap(find.text(l.playerAudioAndSubtitles));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('panel-sheet')), findsOneWidget);

        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('panel-sheet')), findsNothing);
        expect(find.byType(PlayerScreen), findsOneWidget);
        expect(find.text('home'), findsNothing);

        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        expect(find.text('home'), findsOneWidget);
        expect(window.fullScreenCalls, [true, false]);
        expect(window.orientationCalls, ['lock', 'unlock']);
        await unmount(tester);
      },
    );

    testWidgets(
      'telefono: il comando manuale di schermo intero aggiorna anche il '
      'blocco orientamento',
      (tester) async {
        await pumpPlayer(tester, surfaceSize: _phone);
        expect(window.fullScreenCalls, [true]);
        expect(window.orientationCalls, ['lock']);

        await tester.tap(find.byKey(const Key('player-more-controls')));
        await tester.pumpAndSettle();
        await tester.tap(find.text(l.playerExitFullscreen));
        await tester.pumpAndSettle();
        expect(window.fullScreenCalls, [true, false]);
        expect(window.orientationCalls, ['lock', 'unlock']);

        await tester.tap(find.byKey(const Key('player-more-controls')));
        await tester.pumpAndSettle();
        await tester.tap(find.text(l.playerFullscreen));
        await tester.pumpAndSettle();
        expect(window.fullScreenCalls, [true, false, true]);
        expect(window.orientationCalls, ['lock', 'unlock', 'lock']);
        await unmount(tester);
      },
    );

    testWidgets(
      'tablet: a schermo intero manuale il primo Indietro esce dallo schermo '
      'intero, il secondo dal player',
      (tester) async {
        await pumpPlayer(tester, surfaceSize: _tablet);
        expect(window.fullScreenCalls, isEmpty);

        // A 768 px di larghezza il layout è ancora compatto: il comando sta
        // nel menu "Altro".
        await tester.tap(find.byKey(const Key('player-more-controls')));
        await tester.pumpAndSettle();
        await tester.tap(find.text(l.playerFullscreen));
        await tester.pumpAndSettle();
        expect(window.fullScreenCalls, [true]);

        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        expect(find.byType(PlayerScreen), findsOneWidget);
        expect(find.text('home'), findsNothing);
        expect(window.fullScreenCalls, [true, false]);

        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        expect(find.text('home'), findsOneWidget);
        await unmount(tester);
      },
    );
  });

  group('TrailerScreen su Android mobile', () {
    testWidgets(
      'telefono: entra a schermo intero in orizzontale e Indietro ripristina '
      'tutto tornando alla home',
      (tester) async {
        final api = FakeTrailersApi();
        final engine = FakeVideoEngine();
        final window = FakePlayerWindow();
        final router = GoRouter(
          routes: [
            GoRoute(
              path: '/',
              builder: (context, state) => const Scaffold(body: Text('home')),
            ),
            GoRoute(
              path: '/trailer',
              builder: (context, state) => const TrailerScreen(
                subject: LibraryTrailer('m1'),
                title: 'Dune',
                backdropItemId: 'm1',
              ),
            ),
          ],
        );

        await pumpAppRouter(
          tester,
          router,
          surfaceSize: _phone,
          touch: true,
          overrides: [
            hostPlatformProvider.overrideWithValue(HostPlatform.android),
            trailersApiProvider.overrideWithValue(api),
            videoEngineFactoryProvider.overrideWithValue(() => engine),
            playerWindowProvider.overrideWithValue(window),
            clientInfoProvider.overrideWithValue(testClientInfo),
            playerVolumeProvider.overrideWith(() => FakePlayerVolume(100)),
          ],
        );
        unawaited(router.push('/trailer'));
        await tester.pumpAndSettle();

        expect(window.fullScreenCalls, [true]);
        expect(window.orientationCalls, ['lock']);

        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();

        expect(find.text('home'), findsOneWidget);
        expect(window.fullScreenCalls, [true, false]);
        expect(window.orientationCalls, ['lock', 'unlock']);
      },
    );
  });

  group('TvBackGuard su Android mobile', () {
    testWidgets('chiama onBack per primo e se restituisce true non avvisa',
        (tester) async {
      var backCalls = 0;
      var exitCalls = 0;
      await pumpApp(
        tester,
        Scaffold(
          body: TvBackGuard(
            onBack: () {
              backCalls++;
              return true;
            },
            onExit: () => exitCalls++,
            child: const Text('contenuto'),
          ),
        ),
        overrides: [
          hostPlatformProvider.overrideWithValue(HostPlatform.android),
        ],
      );

      await back(tester);
      expect(backCalls, 1);
      expect(exitCalls, 0);
      expect(find.text(l.tvExitHint), findsNothing);
    });

    testWidgets(
      'senza onBack (o se restituisce false) usa il doppio Indietro per uscire',
      (tester) async {
        var exitCalls = 0;
        await pumpApp(
          tester,
          Scaffold(
            body: TvBackGuard(
              onBack: () => false,
              onExit: () => exitCalls++,
              child: const Text('contenuto'),
            ),
          ),
          overrides: [
            hostPlatformProvider.overrideWithValue(HostPlatform.android),
          ],
        );

        await back(tester);
        expect(find.text(l.tvExitHint), findsOneWidget);
        expect(exitCalls, 0);

        await tester.pump(const Duration(seconds: 1));
        await back(tester);
        expect(exitCalls, 1);
      },
    );

    testWidgets('su Windows senza TV non aggiunge PopScope', (tester) async {
      await pumpApp(
        tester,
        Scaffold(
          body: TvBackGuard(
            onBack: () => true,
            onExit: () {},
            child: const Text('contenuto'),
          ),
        ),
        overrides: [
          hostPlatformProvider.overrideWithValue(HostPlatform.windows),
        ],
      );

      expect(
        find.descendant(
          of: find.byType(TvBackGuard),
          matching: find.byType(PopScope),
        ),
        findsNothing,
      );
    });
  });

  group('ShellSidePanel su Android tablet', () {
    const scrim = Key('android-side-scrim');

    Future<({GoRouter router, ValueNotifier<bool> open, int Function() closes})>
        pumpSidePanelRouter(
      WidgetTester tester, {
      required HostPlatform platform,
      bool updateBlocked = false,
      bool initiallyOpen = true,
    }) async {
      var closes = 0;
      final isOpen = ValueNotifier(initiallyOpen);
      addTearDown(isOpen.dispose);
      final router = GoRouter(
        initialLocation: '/home',
        routes: [
          ShellRoute(
            builder: (context, state, child) => Scaffold(
              body: Stack(
                children: [
                  Positioned.fill(child: child),
                  Positioned.fill(
                    child: ValueListenableBuilder<bool>(
                      valueListenable: isOpen,
                      builder: (context, open, _) => ShellSidePanel(
                        open: open,
                        onClose: () => closes++,
                        scrimKey: scrim,
                        child: const ColoredBox(
                          color: Colors.white,
                          child: Center(child: Text('pannello')),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
            routes: [
              GoRoute(
                path: '/home',
                builder: (context, state) => const Center(child: Text('home')),
              ),
              GoRoute(
                path: '/item/:id',
                builder: (context, state) => Center(
                  child: Text('item ${state.pathParameters['id']}'),
                ),
              ),
            ],
          ),
        ],
      );

      await pumpAppRouter(
        tester,
        router,
        surfaceSize: _tablet,
        touch: true,
        overrides: [
          hostPlatformProvider.overrideWithValue(platform),
          if (updateBlocked) updateBlockedProvider.overrideWithValue(true),
        ],
      );
      unawaited(router.push('/item/1'));
      await tester.pumpAndSettle();
      return (router: router, open: isOpen, closes: () => closes);
    }

    testWidgets(
      'primo Indietro chiude il pannello lasciando /item/1, secondo fa pop '
      'a /home',
      (tester) async {
        final env = await pumpSidePanelRouter(
          tester,
          platform: HostPlatform.android,
        );
        expect(find.text('item 1'), findsOneWidget);

        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        expect(env.closes(), 1);
        expect(find.text('item 1'), findsOneWidget);
        expect(find.text('home'), findsNothing);

        env.open.value = false;
        await tester.pumpAndSettle();

        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        expect(find.text('home'), findsOneWidget);
      },
    );

    testWidgets('con aggiornamento bloccante Indietro non chiude il pannello',
        (tester) async {
      final env = await pumpSidePanelRouter(
        tester,
        platform: HostPlatform.android,
        updateBlocked: true,
      );

      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();

      expect(env.closes(), 0);
    });

    testWidgets('su Windows senza TV Indietro non viene intercettato dal pannello',
        (tester) async {
      final env = await pumpSidePanelRouter(
        tester,
        platform: HostPlatform.windows,
      );

      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();

      expect(env.closes(), 0);
      expect(find.text('home'), findsOneWidget);
    });

    testWidgets('con un dialog aperto Indietro chiude il dialog, non il pannello',
        (tester) async {
      final env = await pumpSidePanelRouter(
        tester,
        platform: HostPlatform.android,
      );
      final dialogContext = tester.element(find.byType(ShellSidePanel));
      unawaited(
        showDialog<void>(
          context: dialogContext,
          builder: (context) => const AlertDialog(content: Text('dialogo')),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('dialogo'), findsOneWidget);

      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();

      expect(find.text('dialogo'), findsNothing);
      expect(env.closes(), 0);
      expect(find.text('item 1'), findsOneWidget);
    });
  });

  group('AppShell su Android mobile', () {
    late List<String> platformMethods;

    setUp(() {
      platformMethods = <String>[];
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(SystemChannels.platform, (call) async {
            platformMethods.add(call.method);
            return null;
          });
    });

    tearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(SystemChannels.platform, null);
    });

    Future<GoRouter> pumpAppShell(
      WidgetTester tester, {
      HostPlatform platform = HostPlatform.android,
    }) async {
      GoRoute page(String path) => GoRoute(
        path: path,
        pageBuilder: (context, state) => NoTransitionPage(
          key: state.pageKey,
          child: Center(child: Text('pagina ${state.uri.path}')),
        ),
      );
      final router = GoRouter(
        initialLocation: '/home',
        routes: [
          ShellRoute(
            builder: (context, state, child) => AppShell(
              location: state.uri.path,
              child: child,
            ),
            routes: [
              page('/home'),
              page('/movies'),
              page('/item/:id'),
            ],
          ),
        ],
      );
      await pumpAppRouter(
        tester,
        router,
        surfaceSize: _phone,
        touch: true,
        overrides: [
          hostPlatformProvider.overrideWithValue(platform),
          sessionControllerProvider.overrideWith(
            () => FakeSessionController(const SessionSignedIn(testUser)),
          ),
          watchPartyDirectoryProvider.overrideWith(FakeWatchPartyDirectory.new),
          syncPlayApiProvider.overrideWithValue(FakeSyncPlayApi()),
          watchPartyEventsProvider.overrideWithValue(const Stream.empty()),
        ],
      );
      await tester.pumpAndSettle();
      return router;
    }

    String location(GoRouter router) =>
        router.routerDelegate.currentConfiguration.last.matchedLocation;

    testWidgets('da /item/1 Indietro torna a /home senza avviso né uscita',
        (tester) async {
      final router = await pumpAppShell(tester);
      unawaited(router.push('/item/1'));
      await tester.pumpAndSettle();
      expect(find.text('pagina /item/1'), findsOneWidget);

      await back(tester);
      await tester.pumpAndSettle();

      expect(location(router), '/home');
      expect(find.text(l.tvExitHint), findsNothing);
      expect(platformMethods, isNot(contains('SystemNavigator.pop')));
    });

    testWidgets('da /movies senza stack Indietro porta a /home', (tester) async {
      final router = await pumpAppShell(tester);
      router.go('/movies');
      await tester.pumpAndSettle();
      expect(router.canPop(), isFalse);

      await back(tester);
      await tester.pumpAndSettle();

      expect(location(router), '/home');
      expect(find.text(l.tvExitHint), findsNothing);
      expect(platformMethods, isNot(contains('SystemNavigator.pop')));
    });

    testWidgets(
      'da /home il primo Indietro mostra l\'avviso e il secondo entro la '
      'finestra chiama SystemNavigator.pop',
      (tester) async {
        final router = await pumpAppShell(tester);
        expect(router.canPop(), isFalse);

        await back(tester);
        expect(find.text(l.tvExitHint), findsOneWidget);
        expect(platformMethods, isNot(contains('SystemNavigator.pop')));

        await tester.pump(const Duration(seconds: 1));
        await back(tester);
        expect(platformMethods, contains('SystemNavigator.pop'));
      },
    );

    testWidgets(
      'cambiare scheda e tornare a /home azzera la finestra del doppio Indietro',
      (tester) async {
        final router = await pumpAppShell(tester);

        await back(tester);
        expect(find.text(l.tvExitHint), findsOneWidget);
        await tester.pump(const Duration(milliseconds: 500));

        router.go('/movies');
        await tester.pumpAndSettle();
        router.go('/home');
        await tester.pumpAndSettle();

        await back(tester);
        expect(platformMethods, isNot(contains('SystemNavigator.pop')));
        expect(find.text(l.tvExitHint), findsOneWidget);
      },
    );

    testWidgets('su Windows senza TV AppShell non avvolge con PopScope(canPop: false)',
        (tester) async {
      await pumpAppShell(tester, platform: HostPlatform.windows);

      final blockingScopes = tester.widgetList<PopScope<Object?>>(
        find.descendant(
          of: find.byType(AppShell),
          matching: find.byWidgetPredicate(
            (widget) => widget is PopScope && !widget.canPop,
          ),
        ),
      );
      expect(blockingScopes, isEmpty);
    });
  });
}
