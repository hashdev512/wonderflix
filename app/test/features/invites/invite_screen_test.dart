import 'package:clock/clock.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:wonderflix/core/jellyfin/auth_models.dart';
import 'package:wonderflix/core/social/invite_api.dart';
import 'package:wonderflix/core/social/invite_models.dart';
import 'package:wonderflix/core/storage/profile_store.dart';
import 'package:wonderflix/features/auth/session_controller.dart';
import 'package:wonderflix/features/invites/invite_code_parser.dart';
import 'package:wonderflix/features/invites/invite_screen.dart';

import '../../support/fake_session_controller.dart';
import '../../support/invite_fakes.dart';
import '../../support/pump_app.dart';

/// Estende [FakeSessionController] per registrare l'ordine tra
/// `prepareLogin()` e `loginWithPassword()`, e opzionalmente fallire solo
/// al primo tentativo di accesso.
class _OrderRecordingSession extends FakeSessionController {
  _OrderRecordingSession(
    super.initial, {
    super.loginError,
    this.failFirstLogin = false,
  });

  final bool failFirstLogin;
  final events = <String>[];
  int _attempt = 0;

  @override
  void prepareLogin() {
    events.add('prepareLogin');
    super.prepareLogin();
  }

  @override
  Future<void> loginWithPassword(String username, String password) async {
    events.add('login:$username:$password');
    _attempt++;
    if (failFirstLogin && _attempt == 1) {
      throw const ProfileLimitException();
    }
    await super.loginWithPassword(username, password);
  }

  @override
  Future<void> switchAccountWithPassword(
    String username,
    String password,
  ) async {
    events.add('switch:$username:$password');
    _attempt++;
    if (failFirstLogin && _attempt == 1) {
      throw const ProfileLimitException();
    }
    await super.loginWithPassword(username, password);
  }
}

void main() {
  group('parseInviteCode', () {
    test('estrae lo slug da codici grezzi e URL con hash o percorso', () {
      expect(parseInviteCode('marco-trial'), 'marco-trial');
      expect(parseInviteCode('  marco-trial  '), 'marco-trial');
      expect(
        parseInviteCode('https://host/wonderflix/#/invite/marco-trial'),
        'marco-trial',
      );
      expect(
        parseInviteCode('https://host/wonderflix/#/invite/marco-trial/'),
        'marco-trial',
      );
      expect(
        parseInviteCode('https://host/invite/marco-trial'),
        'marco-trial',
      );
      expect(
        parseInviteCode('https://host/invite/marco-trial?foo=bar#top'),
        'marco-trial',
      );
      expect(parseInviteCode('/#/invite/marco-trial?foo=bar'), 'marco-trial');
      expect(parseInviteCode('/invite/marco-trial/extra'), 'marco-trial');
      expect(
        parseInviteCode('https://host/wonderflix/#/invite/marco%20trial'),
        'marco trial',
      );
      expect(
        parseInviteCode('https://host/wonderflix/#/invite/a%2Fb'),
        'a/b',
      );
    });

    test('ritorna null per stringhe vuote o link senza codice', () {
      expect(parseInviteCode(''), isNull);
      expect(parseInviteCode('   '), isNull);
      expect(parseInviteCode('https://host/wonderflix/#/invite/'), isNull);
      expect(parseInviteCode('https://host/wonderflix/#/invite///?a=1'), isNull);
      expect(parseInviteCode('https://host/invite/'), isNull);
      expect(parseInviteCode('/#/invite/?foo=bar'), isNull);
      expect(parseInviteCode('/invite'), isNull);
      expect(parseInviteCode('https://host/wonderflix/'), isNull);
      expect(parseInviteCode('https://host/wonderflix/#/invite/%20%20'), isNull);
    });
  });

  group('InviteScreen', () {
    Future<({GoRouter router, FakeInviteApi api, _OrderRecordingSession session})>
        pumpInviteRouter(
      WidgetTester tester, {
      required String initialLocation,
      SessionState initialSession = const SessionSignedOut(),
      FakeInviteApi? api,
      Object? loginError,
      bool failFirstLogin = false,
      Size surfaceSize = const Size(1440, 900),
    }) async {
      final inviteApi = api ?? FakeInviteApi();
      final session = _OrderRecordingSession(
        initialSession,
        loginError: loginError,
        failFirstLogin: failFirstLogin,
      );
      final router = GoRouter(
        initialLocation: initialLocation,
        routes: [
          GoRoute(
            path: '/invite',
            builder: (context, state) => InviteScreen(
              key: ValueKey(state.uri.toString()),
              initialCode: null,
            ),
          ),
          GoRoute(
            path: '/invite/:code',
            builder: (context, state) => InviteScreen(
              key: ValueKey(state.uri.toString()),
              initialCode: state.pathParameters['code'],
            ),
          ),
          GoRoute(
            path: '/login',
            builder: (context, state) => const Scaffold(body: Text('login-page')),
          ),
          GoRoute(
            path: '/home',
            builder: (context, state) => const Scaffold(body: Text('home-page')),
          ),
        ],
      );
      await pumpAppRouter(
        tester,
        router,
        surfaceSize: surfaceSize,
        overrides: [
          sessionControllerProvider.overrideWith(() => session),
          ...inviteTestOverrides(inviteApi),
        ],
      );
      await tester.pumpAndSettle();
      return (router: router, api: inviteApi, session: session);
    }

    testWidgets('inserimento codice: parsa URL incollato e naviga a /invite/:code',
        (tester) async {
      final env = await pumpInviteRouter(tester, initialLocation: '/invite');

      expect(find.text("Inserisci il codice d'invito"), findsOneWidget);
      await tester.enterText(
        find.byKey(const Key('invite-code-input')),
        'https://host/wonderflix/#/invite/marco-trial?ref=1',
      );
      await tester.tap(find.byKey(const Key('invite-continue')));
      await tester.pumpAndSettle();

      expect(
        env.router.routerDelegate.currentConfiguration.uri.path,
        '/invite/marco-trial',
      );
      expect(env.api.calls, ['getPublic:marco-trial']);
    });

    testWidgets('inserimento codice vuoto: errore inline e nessuna navigazione',
        (tester) async {
      final env = await pumpInviteRouter(tester, initialLocation: '/invite');

      await tester.enterText(
        find.byKey(const Key('invite-code-input')),
        'https://host/#/invite/',
      );
      await tester.tap(find.byKey(const Key('invite-continue')));
      await tester.pump();

      expect(find.text("Codice d'invito non valido."), findsOneWidget);
      expect(env.router.routerDelegate.currentConfiguration.uri.path, '/invite');
    });

    testWidgets('torna all\'accesso porta a /login', (tester) async {
      final env = await pumpInviteRouter(tester, initialLocation: '/invite');

      await tester.tap(find.byKey(const Key('invite-back-to-login')));
      await tester.pumpAndSettle();

      expect(env.router.routerDelegate.currentConfiguration.uri.path, '/login');
    });

    testWidgets('errore caricamento invito: mostra messaggio e azioni di uscita',
        (tester) async {
      final api = FakeInviteApi()..publicInviteFailure = InviteFailure.inviteExpired;
      final env = await pumpInviteRouter(
        tester,
        initialLocation: '/invite/scaduto',
        api: api,
      );

      expect(find.text('Questo invito è scaduto.'), findsOneWidget);
      await tester.tap(find.byKey(const Key('invite-try-another')));
      await tester.pumpAndSettle();
      expect(env.router.routerDelegate.currentConfiguration.uri.path, '/invite');
    });

    testWidgets('mostra avvisi scadenza, canali attivi e valida lato client',
        (tester) async {
      final fixedNow = DateTime.utc(2026, 12, 19, 10, 0);
      final api = FakeInviteApi()
        ..publicInviteResult = PublicInvite(
          code: 'abc',
          linkExpiresAt: fixedNow.add(const Duration(hours: 3)),
          userDurationMinutes: 60 * 24 * 7,
          channels: const AccountChannels(discord: false, email: true),
          minPasswordLength: 8,
        );

      await withClock(Clock.fixed(fixedNow), () async {
        await pumpInviteRouter(
          tester,
          initialLocation: '/invite/abc',
          api: api,
        );

        expect(
          find.text(
            'Questo invito crea un account temporaneo valido per 7 giorni.',
          ),
          findsOneWidget,
        );
        expect(find.text('Questo link scade tra 3 ore.'), findsOneWidget);
        expect(find.byKey(const Key('invite-email')), findsOneWidget);
        expect(find.byKey(const Key('invite-discord')), findsNothing);

        // Campi vuoti -> nome utente richiesto e password corta.
        await tester.tap(find.byKey(const Key('invite-submit')));
        await tester.pump();
        expect(find.text('Scrivi un nome utente.'), findsOneWidget);
        expect(find.text('Almeno 6 caratteri'), findsOneWidget);
        expect(api.redeemCalls, isEmpty);

        // Password valida ma conferma diversa.
        await tester.enterText(find.byKey(const Key('invite-username')), 'mario');
        await tester.enterText(find.byKey(const Key('invite-password')), '12345678');
        await tester.enterText(
          find.byKey(const Key('invite-confirm-password')),
          '87654321',
        );
        await tester.tap(find.byKey(const Key('invite-submit')));
        await tester.pump();
        expect(find.text('Le password non coincidono'), findsOneWidget);
        expect(api.redeemCalls, isEmpty);

        // L'occhio mostra e nasconde la password.
        bool obscured() => tester
            .widget<TextField>(find.byKey(const Key('invite-password')))
            .obscureText;
        expect(obscured(), isTrue);
        await tester.tap(find.byKey(const Key('invite-password-eye')));
        await tester.pump();
        expect(obscured(), isFalse);
        expect(find.byIcon(LucideIcons.eyeOff), findsOneWidget);
      });
    });

    testWidgets('riscatto riuscito da disconnesso: prepareLogin, login e /home',
        (tester) async {
      final api = FakeInviteApi()
        ..publicInviteResult = const PublicInvite(
          code: 'CANONICAL',
          channels: AccountChannels(discord: true, email: true),
          minPasswordLength: 6,
        )
        ..redeemResult = const RedeemInviteResult(
          userId: 'u-99',
          username: 'mario',
        );
      final env = await pumpInviteRouter(
        tester,
        initialLocation: '/invite/canonical',
        api: api,
      );

      await tester.enterText(find.byKey(const Key('invite-username')), 'mario');
      await tester.enterText(find.byKey(const Key('invite-password')), 'segreta1');
      await tester.enterText(
        find.byKey(const Key('invite-confirm-password')),
        'segreta1',
      );
      await tester.enterText(
        find.byKey(const Key('invite-email')),
        'mario@example.com',
      );
      await tester.enterText(find.byKey(const Key('invite-discord')), '  ');
      await tester.tap(find.byKey(const Key('invite-submit')));
      await tester.pumpAndSettle();

      expect(api.redeemCalls, hasLength(1));
      final call = api.redeemCalls.single;
      expect(call.code, 'CANONICAL');
      expect(call.username, 'mario');
      expect(call.password, 'segreta1');
      expect(call.email, 'mario@example.com');
      expect(call.discord, isNull);
      expect(call.language, 'it');

      expect(env.session.events, ['prepareLogin', 'login:mario:segreta1']);
      expect(env.router.routerDelegate.currentConfiguration.uri.path, '/home');
    });

    testWidgets(
        'riscatto riuscito ma auto-login fallisce: mostra vista retry senza re-POST',
        (tester) async {
      final api = FakeInviteApi()
        ..publicInviteResult = const PublicInvite(
          code: 'RETRY1',
          channels: AccountChannels(discord: false, email: false),
          minPasswordLength: 6,
        )
        ..redeemResult = const RedeemInviteResult(
          userId: 'u-2',
          username: 'luigi',
        );
      final env = await pumpInviteRouter(
        tester,
        initialLocation: '/invite/RETRY1',
        api: api,
        failFirstLogin: true,
      );

      await tester.enterText(find.byKey(const Key('invite-username')), 'luigi');
      await tester.enterText(find.byKey(const Key('invite-password')), 'segreta1');
      await tester.enterText(
        find.byKey(const Key('invite-confirm-password')),
        'segreta1',
      );
      await tester.tap(find.byKey(const Key('invite-submit')));
      await tester.pumpAndSettle();

      expect(find.text('Account creato'), findsOneWidget);
      expect(find.text('Benvenuto su WonderFlix, luigi!'), findsOneWidget);
      expect(
        find.text(
          "Account creato, ma l'accesso automatico non è riuscito. Accedi dalla schermata di login.",
        ),
        findsOneWidget,
      );
      expect(find.text('Massimo 5 profili'), findsOneWidget);
      expect(api.redeemCalls, hasLength(1));

      // Retry: chiama prepareLogin + loginWithPassword senza rifare redeemInvite.
      await tester.tap(find.byKey(const Key('invite-sign-in-as')));
      await tester.pumpAndSettle();

      expect(api.redeemCalls, hasLength(1));
      expect(env.session.events, [
        'prepareLogin',
        'login:luigi:segreta1',
        'prepareLogin',
        'login:luigi:segreta1',
      ]);
      expect(env.router.routerDelegate.currentConfiguration.uri.path, '/home');
    });

    testWidgets(
        'utente già connesso: banner informativo, nessun auto-login, scelta manuale',
        (tester) async {
      final api = FakeInviteApi()
        ..publicInviteResult = const PublicInvite(
          code: 'SIGNED',
          channels: AccountChannels(discord: false, email: false),
          minPasswordLength: 6,
        )
        ..redeemResult = const RedeemInviteResult(
          userId: 'u-3',
          username: 'peach',
        );
      final env = await pumpInviteRouter(
        tester,
        initialLocation: '/invite/SIGNED',
        initialSession: const SessionSignedIn(
          JellyfinUser(id: 'u-admin', name: 'Admin'),
        ),
        api: api,
      );

      expect(find.text('Sei già connesso come Admin.'), findsOneWidget);
      expect(find.byKey(const Key('invite-back-to-app')), findsOneWidget);

      await tester.enterText(find.byKey(const Key('invite-username')), 'peach');
      await tester.enterText(find.byKey(const Key('invite-password')), 'segreta1');
      await tester.enterText(
        find.byKey(const Key('invite-confirm-password')),
        'segreta1',
      );
      await tester.tap(find.byKey(const Key('invite-submit')));
      await tester.pumpAndSettle();

      expect(env.session.events, isEmpty);
      expect(find.text('Account creato'), findsOneWidget);
      expect(find.text('Benvenuto su WonderFlix, peach!'), findsOneWidget);
      expect(find.text('Accedi come peach'), findsOneWidget);
      expect(find.text('Torna a WonderFlix'), findsOneWidget);

      await tester.tap(find.byKey(const Key('invite-sign-in-as')));
      await tester.pumpAndSettle();

      expect(env.session.events, ['switch:peach:segreta1']);
      expect(env.router.routerDelegate.currentConfiguration.uri.path, '/home');
    });

    testWidgets('errori campo-specifici ed errori fatali dal server',
        (tester) async {
      final api = FakeInviteApi()
        ..publicInviteResult = const PublicInvite(
          code: 'ERR',
          channels: AccountChannels(discord: true, email: true),
          minPasswordLength: 6,
        )
        ..redeemFailure = InviteFailure.usernameTaken;
      await pumpInviteRouter(
        tester,
        initialLocation: '/invite/ERR',
        api: api,
      );

      await tester.enterText(find.byKey(const Key('invite-username')), 'mario');
      await tester.enterText(find.byKey(const Key('invite-password')), 'segreta1');
      await tester.enterText(
        find.byKey(const Key('invite-confirm-password')),
        'segreta1',
      );
      await tester.tap(find.byKey(const Key('invite-submit')));
      await tester.pump();
      expect(find.text('Questo nome utente è già in uso.'), findsOneWidget);

      api.redeemFailure = InviteFailure.memberNotFound;
      await tester.tap(find.byKey(const Key('invite-submit')));
      await tester.pump();
      expect(
        find.text('Nome utente non trovato nel server Discord.'),
        findsOneWidget,
      );

      api.redeemFailure = InviteFailure.inviteExhausted;
      await tester.tap(find.byKey(const Key('invite-submit')));
      await tester.pump();
      expect(
        find.text(
          'Questo invito ha già raggiunto il numero massimo di utilizzi.',
        ),
        findsOneWidget,
      );
      expect(find.byKey(const Key('invite-try-another')), findsOneWidget);
    });
  });
}
