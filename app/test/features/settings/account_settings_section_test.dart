import 'dart:async';

import 'package:clock/clock.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/misc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:wonderflix/app/providers.dart';
import 'package:wonderflix/app/theme.dart';
import 'package:wonderflix/core/jellyfin/auth_api.dart';
import 'package:wonderflix/core/jellyfin/auth_models.dart';
import 'package:wonderflix/core/jellyfin/jellyfin_http.dart';
import 'package:wonderflix/core/social/account_api.dart';
import 'package:wonderflix/core/social/account_models.dart';
import 'package:wonderflix/features/auth/session_controller.dart';
import 'package:wonderflix/features/invites/invite_labels.dart';
import 'package:wonderflix/features/settings/account_settings_section.dart';

import '../../support/account_fakes.dart';
import '../../support/fake_adapter.dart';
import '../../support/fake_session_controller.dart';
import '../../support/pump_app.dart';
import '../../support/test_data.dart';

void main() {
  late FakeAccountApi api;

  setUp(() => api = FakeAccountApi());

  Future<void> pumpSection(
    WidgetTester tester, {
    bool available = true,
    JellyfinUser user = testUser,
    List<Override> extra = const [],
    Size surfaceSize = const Size(1440, 900),
    FakeSessionController? session,
  }) async {
    await pumpApp(
      tester,
      const Scaffold(
          body: SingleChildScrollView(child: AccountSettingsSection())),
      overrides: [
        sessionControllerProvider.overrideWith(
            () => session ?? FakeSessionController(SessionSignedIn(user))),
        ...accountTestOverrides(api, available: available),
        ...extra,
      ],
      surfaceSize: surfaceSize,
    );
    // I contatti arrivano.
    await tester.pump();
  }

  testWidgets('senza la funzione account: il cambio password, niente contatti',
      (tester) async {
    await pumpSection(tester, available: false);

    expect(find.text('Cambia password'), findsOneWidget);
    expect(find.text('Mario'), findsOneWidget);
    expect(find.text('Contatti per il recupero'), findsNothing);
    expect(api.contactsCalls, 0);
  });

  testWidgets('tessera: avatar che apre il dialogo, niente bottone',
      (tester) async {
    await pumpSection(tester, available: false);

    expect(find.widgetWithText(OutlinedButton, 'Cambia immagine'),
        findsNothing);
    expect(find.byKey(const Key('settings-change-password')), findsOneWidget);
    expect(find.byKey(const Key('settings-quick-connect')), findsOneWidget);
    expect(find.text('Autorizza un dispositivo'), findsOneWidget);
    expect(find.text('Cambia profilo'), findsOneWidget);

    await tester.tap(find.byKey(const Key('settings-change-image')));
    await tester.pumpAndSettle();
    expect(find.text('Immagine di Mario'), findsOneWidget);
  });

  testWidgets('avatar annunciato come Cambia immagine',
      (tester) async {
    final semantics = tester.ensureSemantics();
    await pumpSection(tester, available: false);

    expect(find.bySemanticsLabel('Cambia immagine'), findsOneWidget);
    semantics.dispose();
  });

  testWidgets('tag Admin: assente per gli altri', (tester) async {
    await pumpSection(tester, available: false);
    expect(find.text('Admin'), findsNothing);
  });

  testWidgets('tag Admin: presente per gli admin', (tester) async {
    await pumpSection(tester,
        available: false,
        user: const JellyfinUser(
            id: 'u1', name: 'Mario', isAdministrator: true));
    expect(find.text('Admin'), findsOneWidget);
  });

  testWidgets('Esci: dopo i contatti, da solo, col colore di errore',
      (tester) async {
    final session = FakeSessionController(const SessionSignedIn(testUser));
    await pumpSection(tester, session: session);

    final logout = find.byKey(const Key('settings-logout'));
    expect(tester.getTopLeft(logout).dy,
        greaterThan(tester.getBottomLeft(find.text('Non collegato').last).dy));
    final button = tester.widget<OutlinedButton>(logout);
    expect(button.style!.foregroundColor!.resolve({}), WfColors.error);
    expect(button.style!.side!.resolve({})!.color, WfColors.error);

    await tester.tap(logout);
    await tester.pump();
    expect(session.logoutCalls, 1);
  });

  testWidgets('stretto: il tagliando sta sopra il nome', (tester) async {
    await pumpSection(tester,
        available: false, surfaceSize: const Size(400, 900));
    final avatar = find.byKey(const Key('settings-change-image'));
    expect(tester.getBottomLeft(avatar).dy,
        lessThan(tester.getTopLeft(find.text('Mario')).dy));
    expect(tester.takeException(), isNull);
  });

  testWidgets('largo: il tagliando sta a sinistra del nome', (tester) async {
    await pumpSection(tester, available: false);
    expect(
        tester.getTopRight(find.byKey(const Key('settings-change-image'))).dx,
        lessThan(tester.getTopLeft(find.text('Mario')).dx));
  });

  testWidgets('senza utente: solo Cambia profilo e Esci, niente tessera',
      (tester) async {
    await pumpApp(
      tester,
      const Scaffold(
          body: SingleChildScrollView(child: AccountSettingsSection())),
      overrides: [
        sessionControllerProvider.overrideWith(
            () => FakeSessionController(const SessionSignedOut())),
        ...accountTestOverrides(api),
      ],
    );
    await tester.pump();

    expect(find.text('Cambia profilo'), findsOneWidget);
    expect(find.byKey(const Key('settings-logout')), findsOneWidget);
    expect(find.byKey(const Key('settings-change-image')), findsNothing);
    expect(find.byKey(const Key('settings-change-password')), findsNothing);
    expect(find.text('Contatti per il recupero'), findsNothing);
  });

  testWidgets('righe: collegato, canale spento, il testo sotto',
      (tester) async {
    api.contactsResult = const AccountContacts(
        discordAvailable: true, emailAvailable: false, discordName: 'garg');
    await pumpSection(tester);

    expect(find.text('Contatti per il recupero'), findsOneWidget);
    expect(find.text('Collegato: garg'), findsOneWidget);
    expect(find.text('Non disponibile su questo server'), findsOneWidget);
    expect(find.text('Cambia'), findsOneWidget);
    expect(find.byKey(const Key('account-unlink-Discord')), findsOneWidget);
    expect(find.byKey(const Key('account-link-Email')), findsNothing);
    expect(find.byKey(const Key('account-unlink-Email')), findsNothing);
    expect(find.text('Servono per recuperare la password se la dimentichi.'),
        findsOneWidget);
  });

  testWidgets('contatti in arrivo: lo spinner, poi le righe', (tester) async {
    api.contactsGate = Completer<void>();
    await pumpSection(tester);

    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    expect(find.byKey(const Key('account-contact-Discord')), findsNothing);

    // Mentre c'è lo spinner `pumpAndSettle` non finirebbe: si usa `pump`.
    api.contactsGate!.complete();
    await tester.pump();
    await tester.pump();
    expect(find.byType(CircularProgressIndicator), findsNothing);
    expect(find.byKey(const Key('account-contact-Discord')), findsOneWidget);
  });

  testWidgets('i pulsanti dicono il canale allo screen reader',
      (tester) async {
    final semantics = tester.ensureSemantics();
    api.contactsResult = const AccountContacts(
        discordAvailable: true, emailAvailable: true, discordName: 'garg');
    await pumpSection(tester);

    expect(find.bySemanticsLabel('Cambia Discord'), findsOneWidget);
    expect(find.bySemanticsLabel('Scollega Discord'), findsOneWidget);
    expect(find.bySemanticsLabel('Collega Email'), findsOneWidget);
    // Prima della fine del test: dopo, `flutter_test` la darebbe per persa.
    semantics.dispose();
  });

  testWidgets('righe: su uno schermo largo non vanno oltre le sezioni',
      (tester) async {
    await pumpSection(tester);

    final row = find.byKey(const Key('account-contact-Discord'));
    expect(tester.getSize(row).width, lessThanOrEqualTo(1040));
  });

  testWidgets('canale spento con il contatto: si può scollegare',
      (tester) async {
    api.contactsResult = const AccountContacts(
        discordAvailable: true, email: 'a@example.com');
    await pumpSection(tester);

    expect(find.text('Non disponibile su questo server'), findsOneWidget);
    expect(find.byKey(const Key('account-link-Email')), findsNothing);
    expect(find.byKey(const Key('account-unlink-Email')), findsOneWidget);
  });

  testWidgets('admin: anche la frase sul recupero automatico', (tester) async {
    await pumpSection(tester,
        user: const JellyfinUser(
            id: 'u1', name: 'Mario', isAdministrator: true));

    expect(
        find.text('Servono per recuperare la password se la dimentichi. '
            'Gli admin non possono usare il recupero automatico.'),
        findsOneWidget);
  });

  testWidgets('Collega: la finestra, poi la riga collegata', (tester) async {
    api.confirmResult = const AccountContacts(
        discordAvailable: true, emailAvailable: true, email: 'a@example.com');
    await pumpSection(tester);
    expect(find.text('Non collegato'), findsNWidgets(2));

    await tester.tap(find.byKey(const Key('account-link-Email')));
    await tester.pumpAndSettle();
    await tester.enterText(
        find.byKey(const Key('link-target')), 'a@example.com');
    await tester.tap(find.byKey(const Key('link-submit')));
    await tester.pump();
    await tester.enterText(find.byKey(const Key('link-code')), '123456');
    await tester.tap(find.byKey(const Key('link-submit')));
    await tester.pumpAndSettle();

    expect(find.text('Collegato: a@example.com'), findsOneWidget);
    expect(find.text('Contatto collegato'), findsOneWidget);
    // I contatti nuovi vengono da Confirm, senza rileggerli.
    expect(api.contactsCalls, 1);
  });

  testWidgets('Scollega: la password, poi i contatti riletti', (tester) async {
    api.contactsResult = const AccountContacts(
        discordAvailable: true, emailAvailable: true, discordName: 'garg');
    await pumpSection(tester);

    await tester.tap(find.byKey(const Key('account-unlink-Discord')));
    await tester.pumpAndSettle();
    api.contactsResult =
        const AccountContacts(discordAvailable: true, emailAvailable: true);
    await tester.enterText(find.byKey(const Key('unlink-password')), 'segreta');
    await tester.tap(find.byKey(const Key('unlink-submit')));
    await tester.pumpAndSettle();

    expect(api.unlinkCalls.single, (AccountChannel.discord, 'segreta'));
    expect(find.text('Contatto scollegato'), findsOneWidget);
    expect(find.text('Non collegato'), findsNWidgets(2));
    expect(api.contactsCalls, 2);
  });

  testWidgets('contatti non letti: messaggio e Riprova', (tester) async {
    api.contactsFailure = AccountFailure.network;
    await pumpSection(tester);
    expect(find.text('Non è stato possibile leggere i contatti'),
        findsOneWidget);

    api.contactsFailure = null;
    await tester.tap(find.text('Riprova'));
    await tester.pump();
    await tester.pump();
    expect(find.text('Non collegato'), findsNWidgets(2));
  });

  testWidgets('Cambia password: avviso dopo il cambio', (tester) async {
    final adapter = FakeAdapter((_) => const FakeResponse(204));
    await pumpSection(tester, available: false, extra: [
      authApiProvider.overrideWithValue(AuthApi(JellyfinHttp(
          baseUrl: testServerUrl,
          clientInfo: testClientInfo,
          adapter: adapter))),
    ]);

    await tester.tap(find.byKey(const Key('settings-change-password')));
    await tester.pumpAndSettle();
    await tester.enterText(
        find.byKey(const Key('change-password-new')), 'nuova123');
    await tester.enterText(
        find.byKey(const Key('change-password-confirm')), 'nuova123');
    await tester.tap(find.byKey(const Key('change-password-submit')));
    await tester.pumpAndSettle();

    expect(
        find.text(
            'Password cambiata. Gli altri dispositivi dovranno rientrare.'),
        findsOneWidget);
  });

  testWidgets('Quick Connect: avviso dopo il dispositivo autorizzato',
      (tester) async {
    // Enabled e Authorize rispondono entrambi `true`.
    final adapter = FakeAdapter((_) => const FakeResponse(200, true));
    await pumpSection(tester, available: false, extra: [
      authApiProvider.overrideWithValue(AuthApi(JellyfinHttp(
          baseUrl: testServerUrl,
          clientInfo: testClientInfo,
          adapter: adapter))),
    ]);

    await tester.tap(find.byKey(const Key('settings-quick-connect')));
    await tester.pumpAndSettle();
    await tester.enterText(
        find.byKey(const Key('authorize-device-code')), '482913');
    await tester.tap(find.byKey(const Key('authorize-device-submit')));
    await tester.pumpAndSettle();

    expect(adapter.requests.last.path, '/QuickConnect/Authorize');
    expect(find.text('Dispositivo autorizzato.'), findsOneWidget);
  });

  testWidgets('account senza scadenza: nessun banner di scadenza',
      (tester) async {
    api.contactsResult = const AccountContacts(
      discordAvailable: true,
      emailAvailable: true,
    );
    await pumpSection(tester);

    expect(
      find.byKey(const Key('settings-account-expiry-banner')),
      findsNothing,
    );
    expect(api.contactsCalls, 1);
  });

  testWidgets('account a scadenza lontana (> 2 giorni): mostra la data',
      (tester) async {
    final now = DateTime.utc(2026, 12, 19, 12);
    final expiresAt = now.add(const Duration(days: 10));
    final expectedDate =
        formatExpiryDate(expiresAt, locale: const Locale('it'));
    await withClock(Clock.fixed(now), () async {
      api.contactsResult = AccountContacts(
        discordAvailable: true,
        emailAvailable: true,
        accountExpiresAt: expiresAt,
      );
      await pumpSection(tester);

      final banner = find.byKey(const Key('settings-account-expiry-banner'));
      expect(banner, findsOneWidget);
      expect(
        find.text('Il tuo account scade il $expectedDate.'),
        findsOneWidget,
      );
      expect(api.contactsCalls, 1);
    });
  });

  testWidgets('account in scadenza (<= 2 giorni): mostra tempo rimasto e data',
      (tester) async {
    final now = DateTime.utc(2026, 12, 19, 12);
    final expiresAt = now.add(const Duration(hours: 18));
    final expectedDate =
        formatExpiryDate(expiresAt, locale: const Locale('it'));
    await withClock(Clock.fixed(now), () async {
      api.contactsResult = AccountContacts(
        discordAvailable: true,
        emailAvailable: true,
        accountExpiresAt: expiresAt,
      );
      await pumpSection(tester);

      final banner = find.byKey(const Key('settings-account-expiry-banner'));
      expect(banner, findsOneWidget);
      expect(
        find.textContaining('Il tuo account scade tra 18 ore.'),
        findsOneWidget,
      );
      expect(find.textContaining(expectedDate), findsOneWidget);
      expect(api.contactsCalls, 1);
    });
  });

  testWidgets('account con scadenza già passata: mostra data senza "scade tra"',
      (tester) async {
    final now = DateTime.utc(2026, 12, 19, 12);
    final expiresAt = now.subtract(const Duration(hours: 2));
    final expectedDate =
        formatExpiryDate(expiresAt, locale: const Locale('it'));
    await withClock(Clock.fixed(now), () async {
      api.contactsResult = AccountContacts(
        discordAvailable: true,
        emailAvailable: true,
        accountExpiresAt: expiresAt,
      );
      await pumpSection(tester);

      expect(
        find.text('Il tuo account scade il $expectedDate.'),
        findsOneWidget,
      );
      expect(find.textContaining('scade tra'), findsNothing);
      expect(api.contactsCalls, 1);
    });
  });

  testWidgets(
      'funzione account spenta: nessuna chiamata contacts e nessun banner',
      (tester) async {
    api.contactsResult = AccountContacts(
      discordAvailable: true,
      emailAvailable: true,
      accountExpiresAt: DateTime.utc(2026, 12, 25, 12),
    );
    await pumpSection(tester, available: false);

    expect(api.contactsCalls, 0);
    expect(
      find.byKey(const Key('settings-account-expiry-banner')),
      findsNothing,
    );
  });
}
