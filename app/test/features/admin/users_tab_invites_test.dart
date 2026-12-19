import 'dart:async';

import 'package:clock/clock.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:wonderflix/app/theme.dart';
import 'package:wonderflix/core/jellyfin/api_exception.dart';
import 'package:wonderflix/core/social/invite_models.dart';
import 'package:wonderflix/core/social/plugin_admin_models.dart';
import 'package:wonderflix/features/admin/account_recovery_card.dart';
import 'package:wonderflix/features/admin/invite_redemptions_dialog.dart';
import 'package:wonderflix/features/admin/invite_settings_dialog.dart';
import 'package:wonderflix/features/admin/invites_admin_section.dart';
import 'package:wonderflix/features/admin/users_tab.dart';
import 'package:wonderflix/features/auth/session_controller.dart';
import 'package:wonderflix/features/invites/invite_labels.dart';
import 'package:wonderflix/features/social/social_providers.dart';
import 'package:wonderflix/ui/states.dart';

import '../../support/admin_fakes.dart';
import '../../support/fake_session_controller.dart';
import '../../support/invite_fakes.dart';
import '../../support/pump_app.dart';

void main() {
  final fixedNow = DateTime.utc(2026, 12, 15, 12, 0);

  late FakePluginAdminApi plugin;
  late FakeInviteApi inviteApi;
  String? copiedText;

  setUp(() {
    plugin = FakePluginAdminApi();
    inviteApi = FakeInviteApi();
    copiedText = null;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') {
        final args = call.arguments as Map<Object?, Object?>?;
        copiedText = args?['text'] as String?;
      }
      return null;
    });
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, null);
  });

  const inviteFeatures = SocialFeatures(
    inbox: true,
    account: true,
    invites: true,
  );

  AdminInvite sampleInvite({
    String id = 'inv-1',
    String code = 'AMICI2026',
    String? label = 'Gruppo film',
    DateTime? expiresAt,
    int? maxUses = 5,
    int uses = 2,
    int? userDurationMinutes = 10080,
    String? templateUserId = 'u2',
    String? templateUserName = 'garg',
    bool templateMissing = false,
    bool revoked = false,
    InviteStatus status = InviteStatus.active,
    List<InviteRedemption> redeemedBy = const [],
  }) =>
      AdminInvite(
        id: id,
        code: code,
        label: label,
        createdAt: DateTime.utc(2026, 12, 1, 10),
        expiresAt: expiresAt,
        maxUses: maxUses,
        uses: uses,
        userDurationMinutes: userDurationMinutes,
        templateUserId: templateUserId,
        templateUserName: templateUserName,
        templateMissing: templateMissing,
        revoked: revoked,
        status: status,
        redeemedBy: redeemedBy,
      );

  Future<void> pumpUsersTab(
    WidgetTester tester, {
    SocialFeatures features = inviteFeatures,
    Size surfaceSize = const Size(1440, 900),
    Clock? testClock,
  }) async {
    Future<void> run() async {
      await pumpApp(
        tester,
        const Scaffold(body: UsersTab()),
        overrides: adminTestOverrides(
          FakeAdminApi(),
          plugin: plugin,
          inviteApi: inviteApi,
          session: FakeSessionController(const SessionSignedIn(testAdmin)),
          features: features,
        ),
        surfaceSize: surfaceSize,
      );
      await tester.pumpAndSettle();
    }

    if (testClock != null) {
      await withClock(testClock, run);
    } else {
      await run();
    }
  }

  Future<void> openInvitesSubtab(WidgetTester tester) async {
    await tester.tap(find.byKey(const Key('users-subtab-invites')));
    await tester.pumpAndSettle();
  }

  Future<void> openUserMenu(WidgetTester tester, String userId) async {
    await tester.tap(find.byKey(Key('user-menu-$userId')));
    await tester.pumpAndSettle();
  }

  Future<void> openInviteMenu(WidgetTester tester, String inviteId) async {
    await tester.tap(find.byKey(Key('invite-menu-$inviteId')));
    await tester.pumpAndSettle();
  }

  /// Come `users_tab_test.dart`: mentre un'azione di riga è aperta (con lo
  /// spinner nel menu), `pumpAndSettle` andrebbe in timeout.
  Future<void> pumpBusy(WidgetTester tester) async {
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
  }

  void clearSnackBars(WidgetTester tester) {
    ScaffoldMessenger.of(tester.element(find.byType(UsersTab)))
        .clearSnackBars();
  }

  group('userActions con canManageInvites', () {
    const regularUser = AdminAccountUser(
      id: 'u2',
      name: 'garg',
      isAdmin: false,
      enabled: true,
      discordName: 'garg',
    );
    const otherAdmin = AdminAccountUser(
      id: 'u5',
      name: 'altro',
      isAdmin: true,
      enabled: true,
    );

    test('include setExpiry e toggleEnabled solo per non-admin non-self', () {
      expect(
        userActions(regularUser, isMe: false, canManageInvites: true),
        [
          UserAction.setPassword,
          UserAction.sendRecovery,
          UserAction.setExpiry,
          UserAction.toggleEnabled,
          UserAction.unlink,
        ],
      );
      expect(
        userActions(regularUser, isMe: true, canManageInvites: true),
        [UserAction.sendRecovery, UserAction.unlink],
      );
      expect(
        userActions(otherAdmin, isMe: false, canManageInvites: true),
        [UserAction.setPassword],
      );
      expect(
        userActions(regularUser, isMe: false, canManageInvites: false),
        [
          UserAction.setPassword,
          UserAction.sendRecovery,
          UserAction.unlink,
        ],
      );
    });
  });

  group('feature gating f.invites == false', () {
    testWidgets('nessuno switch, nessuna voce inviti, nessuna listInvites()',
        (tester) async {
      plugin.accountUsersValue = [
        AdminAccountUser(
          id: 'u2',
          name: 'garg',
          isAdmin: false,
          enabled: true,
          expiresAt: fixedNow.add(const Duration(days: 5)),
          inviteLabel: 'Gruppo estate',
        ),
      ];

      await withClock(Clock.fixed(fixedNow), () async {
        await pumpUsersTab(
          tester,
          features: const SocialFeatures(inbox: true, account: true),
        );

        expect(find.byKey(const Key('users-subtab-users')), findsNothing);
        expect(find.byKey(const Key('users-subtab-invites')), findsNothing);
        expect(find.byType(InvitesAdminSection), findsNothing);
        expect(find.text('Gruppo estate'), findsNothing);
        expect(find.textContaining('Scade tra'), findsNothing);
        expect(inviteApi.calls, isEmpty);

        await openUserMenu(tester, 'u2');
        expect(find.text('Scadenza account'), findsNothing);
        expect(find.text('Disattiva account'), findsNothing);
        expect(find.text('Riattiva account'), findsNothing);
      });
    });
  });

  group('sub-tab Utenti / Inviti', () {
    testWidgets('mostra conteggi e commuta tra Utenti e Inviti',
        (tester) async {
      inviteApi.overviewValue = AdminInvitesOverview(
        invites: [
          sampleInvite(id: 'inv-1', code: 'ONE'),
          sampleInvite(id: 'inv-2', code: 'TWO'),
        ],
        settings: const InviteSettings(
          publicUrl: 'https://wf.example.com',
          defaultTemplateMissing: false,
          expiryWarningHours: 24,
        ),
      );

      await pumpUsersTab(tester);

      expect(find.text('Utenti (4)'), findsOneWidget);
      expect(find.text('Inviti (2)'), findsOneWidget);
      expect(find.byType(AccountRecoveryBand), findsOneWidget);
      expect(find.byType(InvitesAdminSection), findsNothing);

      await openInvitesSubtab(tester);

      expect(find.byType(AccountRecoveryBand), findsNothing);
      expect(find.byType(InvitesAdminSection), findsOneWidget);
      expect(find.byKey(const Key('invite-card-inv-1')), findsOneWidget);
      expect(find.byKey(const Key('invite-card-inv-2')), findsOneWidget);

      await tester.tap(find.byKey(const Key('users-subtab-users')));
      await tester.pumpAndSettle();

      expect(find.byType(AccountRecoveryBand), findsOneWidget);
      expect(find.byType(InvitesAdminSection), findsNothing);
    });
  });

  group('InvitesAdminSection rendering e stati', () {
    testWidgets('loading, errore con Riprova, e stato vuoto', (tester) async {
      inviteApi.listInvitesError = const ServerUnreachableException();
      await pumpUsersTab(tester);
      await openInvitesSubtab(tester);

      expect(find.byType(ErrorView), findsOneWidget);

      inviteApi.listInvitesError = null;
      await tester.tap(find.text('Riprova'));
      await tester.pumpAndSettle();

      expect(find.text('Nessun invito creato.'), findsOneWidget);
    });

    testWidgets('stati card, template mancante, usi, scadenza, durata, modello',
        (tester) async {
      final pastExpiry = fixedNow.subtract(const Duration(hours: 3));
      final futureExpiry = fixedNow.add(const Duration(hours: 5));
      inviteApi.overviewValue = AdminInvitesOverview(
        invites: [
          sampleInvite(
            id: 'inv-active',
            code: 'ATTIVO01',
            label: 'Amici cinema',
            expiresAt: futureExpiry,
            maxUses: 5,
            uses: 2,
            userDurationMinutes: 10080,
            templateUserId: 'u2',
            templateUserName: 'garg',
            status: InviteStatus.active,
          ),
          sampleInvite(
            id: 'inv-expired',
            code: 'SCADUTO01',
            label: null,
            expiresAt: pastExpiry,
            maxUses: null,
            uses: 1,
            userDurationMinutes: null,
            templateUserId: null,
            templateUserName: null,
            templateMissing: true,
            status: InviteStatus.expired,
          ),
          sampleInvite(
            id: 'inv-exhausted',
            code: 'ESAURITO01',
            expiresAt: null,
            maxUses: 3,
            uses: 3,
            userDurationMinutes: 60,
            templateUserId: 'gone-id',
            templateUserName: null,
            templateMissing: true,
            status: InviteStatus.exhausted,
          ),
          sampleInvite(
            id: 'inv-revoked',
            code: 'REVOCATO01',
            expiresAt: null,
            maxUses: null,
            uses: 0,
            userDurationMinutes: null,
            templateUserId: null,
            templateUserName: null,
            revoked: true,
            status: InviteStatus.revoked,
          ),
        ],
        settings: const InviteSettings(
          publicUrl: 'https://wf.example.com',
          defaultTemplateMissing: false,
          expiryWarningHours: 24,
        ),
      );

      await withClock(Clock.fixed(fixedNow), () async {
        await pumpUsersTab(tester);
        await openInvitesSubtab(tester);

        expect(find.text('ATTIVO01'), findsOneWidget);
        expect(find.text('Amici cinema'), findsOneWidget);
        expect(find.text('Attivo'), findsOneWidget);
        expect(find.text('Scaduto'), findsOneWidget);
        expect(find.text('Esaurito'), findsOneWidget);
        expect(find.text('Revocato'), findsOneWidget);
        expect(find.text('Modello mancante'), findsNWidgets(2));

        expect(find.text('2 su 5 utilizzi'), findsOneWidget);
        expect(find.text('1 utilizzo · illimitati'), findsOneWidget);
        expect(find.text('3 su 3 utilizzi'), findsOneWidget);
        expect(find.text('0 utilizzi · illimitati'), findsOneWidget);

        expect(find.text('Scade tra 5 ore'), findsOneWidget);
        expect(find.text(formatExpiryDate(pastExpiry, locale: const Locale('it'))),
            findsOneWidget);
        expect(find.text('Il link non scade'), findsNWidgets(2));

        expect(find.text('Account valido per 7 giorni'), findsOneWidget);
        expect(find.text('Account valido per 1 ora'), findsOneWidget);
        expect(find.text('Account permanente'), findsNWidgets(2));

        expect(find.text('Modello: garg'), findsOneWidget);
        expect(find.text('Modello: Predefinito'), findsNWidgets(2));
        expect(find.text('Modello: Modello non più disponibile'), findsOneWidget);
      });
    });

    testWidgets('largo: due colonne; stretto 420px: una colonna senza overflow',
        (tester) async {
      inviteApi.overviewValue = AdminInvitesOverview(
        invites: [
          sampleInvite(
            id: 'inv-1',
            code: 'PRIMO123456',
            label: 'Un etichetta molto lunga per verificare il troncamento',
          ),
          sampleInvite(id: 'inv-2', code: 'SECONDO7890'),
        ],
        settings: const InviteSettings(
          publicUrl: '',
          defaultTemplateMissing: false,
          expiryWarningHours: 24,
        ),
      );

      await withClock(Clock.fixed(fixedNow), () async {
        await pumpUsersTab(tester);
        await openInvitesSubtab(tester);

        expect(
          tester.getTopLeft(find.byKey(const Key('invite-card-inv-1'))).dy,
          tester.getTopLeft(find.byKey(const Key('invite-card-inv-2'))).dy,
        );

        await pumpUsersTab(tester, surfaceSize: const Size(420, 900));
        await openInvitesSubtab(tester);

        expect(tester.takeException(), isNull);
        expect(
          tester.getTopLeft(find.byKey(const Key('invite-card-inv-1'))).dx,
          tester.getTopLeft(find.byKey(const Key('invite-card-inv-2'))).dx,
        );
        expect(
          tester.getTopLeft(find.byKey(const Key('invite-card-inv-1'))).dy,
          lessThan(
            tester.getTopLeft(find.byKey(const Key('invite-card-inv-2'))).dy,
          ),
        );
      });
    });

    testWidgets('avviso URL pubblico mancante su desktop e copia codice/link',
        (tester) async {
      inviteApi.overviewValue = AdminInvitesOverview(
        invites: [sampleInvite(id: 'inv-1', code: 'ABC123')],
        settings: const InviteSettings(
          publicUrl: '',
          defaultTemplateMissing: false,
          expiryWarningHours: 24,
        ),
      );

      await pumpUsersTab(tester, surfaceSize: const Size(420, 900));
      await openInvitesSubtab(tester);

      expect(
        find.text(
          'Imposta l\'URL pubblico nelle impostazioni inviti per generare link condivisibili.',
        ),
        findsOneWidget,
      );
      expect(find.text('Copia codice'), findsOneWidget);
      await tester.tap(find.byKey(const Key('invite-copy-inv-1')));
      await tester.pumpAndSettle();

      expect(copiedText, 'ABC123');
      expect(find.text('Codice copiato'), findsOneWidget);
      clearSnackBars(tester);

      // Apri impostazioni dal pulsante rapido nell'avviso e imposta l'URL.
      await tester.tap(find.byKey(const Key('invites-missing-url-settings')));
      await tester.pumpAndSettle();
      expect(find.byType(InviteSettingsDialog), findsOneWidget);

      await tester.enterText(
        find.byKey(const Key('invite-settings-public-url')),
        'https://wf.example.com/wonderflix',
      );
      await tester.tap(find.byKey(const Key('invite-settings-submit')));
      await tester.pumpAndSettle();

      expect(find.text('Impostazioni salvate'), findsOneWidget);
      clearSnackBars(tester);
      expect(
        find.text(
          'Imposta l\'URL pubblico nelle impostazioni inviti per generare link condivisibili.',
        ),
        findsNothing,
      );
      expect(find.text('Copia link'), findsOneWidget);

      await tester.tap(find.byKey(const Key('invite-copy-inv-1')));
      await tester.pumpAndSettle();

      expect(copiedText, 'https://wf.example.com/wonderflix/#/invite/ABC123');
      expect(find.text('Link copiato'), findsOneWidget);
    });
  });

  group('azioni sugli inviti', () {
    testWidgets('crea, modifica, revoca, riattiva, utilizzi, elimina',
        (tester) async {
      inviteApi.overviewValue = AdminInvitesOverview(
        invites: [
          sampleInvite(
            id: 'inv-orig',
            code: 'ORIG1',
            redeemedBy: [
              InviteRedemption(
                userId: 'u9',
                username: 'alice',
                redeemedAt: DateTime.utc(2026, 12, 10, 14),
              ),
            ],
          ),
        ],
        settings: const InviteSettings(
          publicUrl: 'https://wf.example.com',
          defaultTemplateMissing: false,
          expiryWarningHours: 24,
        ),
      );

      await pumpUsersTab(tester);
      await openInvitesSubtab(tester);

      // Crea nuovo invito.
      await tester.tap(find.byKey(const Key('invites-new')));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const Key('invite-editor-code')),
        'NUOVO99',
      );
      await tester.tap(find.byKey(const Key('invite-editor-submit')));
      await tester.pumpAndSettle();

      expect(inviteApi.createCalls.single.code, 'NUOVO99');
      expect(find.text('Invito creato'), findsOneWidget);
      expect(find.text('NUOVO99'), findsOneWidget);
      clearSnackBars(tester);

      // Modifica invito esistente.
      await tester.tap(find.byKey(const Key('invite-edit-inv-orig')));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const Key('invite-editor-label')),
        'Nuova etichetta',
      );
      await tester.tap(find.byKey(const Key('invite-editor-submit')));
      await tester.pumpAndSettle();

      expect(inviteApi.updateCalls.last.$2.label, 'Nuova etichetta');
      expect(find.text('Invito aggiornato'), findsOneWidget);
      expect(find.text('Nuova etichetta'), findsOneWidget);
      clearSnackBars(tester);

      // Revoca.
      await openInviteMenu(tester, 'inv-orig');
      await tester.tap(find.text('Revoca'));
      await tester.pumpAndSettle();

      expect(inviteApi.updateCalls.last.$2.revoked, isTrue);
      expect(find.text('Revocato'), findsOneWidget);
      clearSnackBars(tester);

      // Riattiva.
      await openInviteMenu(tester, 'inv-orig');
      await tester.tap(find.text('Riattiva'));
      await tester.pumpAndSettle();

      expect(inviteApi.updateCalls.last.$2.revoked, isFalse);
      expect(find.text('Invito aggiornato'), findsOneWidget);
      clearSnackBars(tester);

      // Utilizzi (verifica anche che la voce sia tornata "Revoca").
      await openInviteMenu(tester, 'inv-orig');
      expect(find.text('Revoca'), findsOneWidget);
      expect(find.text('Riattiva'), findsNothing);
      await tester.tap(find.text('Utilizzi'));
      await tester.pumpAndSettle();

      expect(find.byType(InviteRedemptionsDialog), findsOneWidget);
      expect(find.text('alice'), findsOneWidget);
      await tester.tap(find.text(
        MaterialLocalizations.of(
          tester.element(find.byType(InviteRedemptionsDialog)),
        ).closeButtonLabel,
      ));
      await tester.pumpAndSettle();

      // Elimina (annulla poi conferma).
      await openInviteMenu(tester, 'inv-orig');
      await tester.tap(find.text('Elimina'));
      await pumpBusy(tester);
      expect(find.text('Eliminare l\'invito ORIG1?'), findsOneWidget);
      await tester.tap(find.text('Annulla'));
      await tester.pumpAndSettle();
      expect(inviteApi.deleteCalls, isEmpty);

      await openInviteMenu(tester, 'inv-orig');
      await tester.tap(find.text('Elimina'));
      await pumpBusy(tester);
      await tester.tap(find.widgetWithText(FilledButton, 'Elimina'));
      await tester.pumpAndSettle();

      expect(inviteApi.deleteCalls, ['inv-orig']);
      expect(find.text('Invito eliminato'), findsOneWidget);
      expect(find.byKey(const Key('invite-card-inv-orig')), findsNothing);
    });

    testWidgets('errore su revoca mostra snackbar localizzato', (tester) async {
      inviteApi.overviewValue = AdminInvitesOverview(
        invites: [sampleInvite(id: 'inv-1', code: 'ORIG1')],
        settings: const InviteSettings(
          publicUrl: 'https://wf.example.com',
          defaultTemplateMissing: false,
          expiryWarningHours: 24,
        ),
      );
      inviteApi.actionError =
          const ServerErrorException(400, {'Code': 'UnknownInvite'});

      await pumpUsersTab(tester);
      await openInvitesSubtab(tester);

      await openInviteMenu(tester, 'inv-1');
      await tester.tap(find.text('Revoca'));
      await tester.pumpAndSettle();

      expect(
        find.text('Codice d\'invito non valido.'),
        findsOneWidget,
      );
    });
  });

  group('AccountUserRow scadenza e stato account', () {
    testWidgets('mostra sottotitolo scadenza su 420px senza overflow e '
        'opacità solo sui disattivati', (tester) async {
      plugin.accountUsersValue = [
        AdminAccountUser(
          id: 'u-soon',
          name: 'NomeMoltoLungoCheNonDeveTraboccare',
          isAdmin: false,
          enabled: true,
          expiresAt: fixedNow.add(const Duration(hours: 6)),
          inviteLabel: 'Gruppo weekend',
        ),
        AdminAccountUser(
          id: 'u-later',
          name: 'marco',
          isAdmin: false,
          enabled: true,
          expiresAt: fixedNow.add(const Duration(days: 10)),
        ),
        AdminAccountUser(
          id: 'u-expired-enabled',
          name: 'paolo',
          isAdmin: false,
          enabled: true,
          expiresAt: fixedNow.subtract(const Duration(hours: 2)),
        ),
        AdminAccountUser(
          id: 'u-disabled',
          name: 'spento',
          isAdmin: false,
          enabled: false,
          expiresAt: fixedNow.subtract(const Duration(days: 1)),
        ),
      ];
      inviteApi.overviewValue = const AdminInvitesOverview(
        invites: [],
        settings: InviteSettings(
          publicUrl: '',
          defaultTemplateMissing: false,
          expiryWarningHours: 24,
        ),
      );

      await withClock(Clock.fixed(fixedNow), () async {
        await pumpUsersTab(tester, surfaceSize: const Size(420, 900));

        expect(tester.takeException(), isNull);
        expect(find.text('Gruppo weekend'), findsOneWidget);

        final soonText = tester.widget<Text>(find.text('Scade tra 6 ore'));
        expect(soonText.style?.color, WfColors.gold);

        final laterText = tester.widget<Text>(find.text('Scade tra 10 giorni'));
        expect(laterText.style?.color, WfColors.creamMuted);

        final expiredWidgets =
            tester.widgetList<Text>(find.text('Scaduto')).toList();
        expect(expiredWidgets, hasLength(2));
        expect(expiredWidgets.first.style?.color, WfColors.error);

        Finder opacityOf(String id) => find.descendant(
              of: find.byKey(ValueKey('user-$id')),
              matching: find.byType(Opacity),
            );
        expect(opacityOf('u-soon'), findsNothing);
        expect(opacityOf('u-later'), findsNothing);
        expect(opacityOf('u-expired-enabled'), findsNothing);
        expect(tester.widget<Opacity>(opacityOf('u-disabled').first).opacity,
            0.55);
      });
    });

    testWidgets('scadenza: salvata e rimossa con snackbar', (tester) async {
      plugin.accountUsersValue = [
        AdminAccountUser(
          id: 'u2',
          name: 'garg',
          isAdmin: false,
          enabled: true,
          expiresAt: fixedNow.add(const Duration(days: 3)),
        ),
      ];

      await withClock(Clock.fixed(fixedNow), () async {
        await pumpUsersTab(tester);

        // Salva preset +7 giorni.
        await openUserMenu(tester, 'u2');
        await tester.tap(find.text('Scadenza account'));
        await pumpBusy(tester);
        await tester.tap(find.byKey(const Key('user-expiry-preset-7')));
        await pumpBusy(tester);
        await tester.tap(find.byKey(const Key('user-expiry-submit')));
        await tester.pumpAndSettle();

        expect(inviteApi.userExpiryCalls.last.userId, 'u2');
        expect(inviteApi.userExpiryCalls.last.expiresAt,
            fixedNow.add(const Duration(days: 7)));
        expect(find.text('Scadenza aggiornata per garg'), findsOneWidget);
        clearSnackBars(tester);

        // Rimuovi scadenza (permanente).
        await openUserMenu(tester, 'u2');
        await tester.tap(find.text('Scadenza account'));
        await pumpBusy(tester);
        await tester.tap(find.byKey(const Key('user-expiry-permanent')));
        await pumpBusy(tester);
        await tester.tap(find.byKey(const Key('user-expiry-submit')));
        await tester.pumpAndSettle();

        expect(inviteApi.userExpiryCalls.last.expiresAt, isNull);
        expect(find.text('Scadenza rimossa per garg'), findsOneWidget);
      });
    });

    testWidgets('disattiva, riattiva normale, riattiva scaduto ed errore',
        (tester) async {
      plugin.accountUsersValue = [
        const AdminAccountUser(
          id: 'u-active',
          name: 'garg',
          isAdmin: false,
          enabled: true,
        ),
        const AdminAccountUser(
          id: 'u-off',
          name: 'lucia',
          isAdmin: false,
          enabled: false,
        ),
        AdminAccountUser(
          id: 'u-exp',
          name: 'vecchio',
          isAdmin: false,
          enabled: false,
          expiresAt: fixedNow.subtract(const Duration(days: 2)),
        ),
      ];

      await withClock(Clock.fixed(fixedNow), () async {
        await pumpUsersTab(tester);

        // Disattiva attivo.
        await openUserMenu(tester, 'u-active');
        await tester.tap(find.text('Disattiva account'));
        await pumpBusy(tester);
        expect(
          find.text(
            'Disattivare l\'account di garg? Le sessioni attive verranno chiuse.',
          ),
          findsOneWidget,
        );
        await tester.tap(
          find.widgetWithText(FilledButton, 'Disattiva account'),
        );
        await tester.pumpAndSettle();
        expect(inviteApi.userEnabledCalls.last,
            (userId: 'u-active', enabled: false));
        expect(find.text('Account di garg disattivato'), findsOneWidget);
        clearSnackBars(tester);

        // Riattiva disattivato non scaduto.
        await openUserMenu(tester, 'u-off');
        await tester.tap(find.text('Riattiva account'));
        await pumpBusy(tester);
        expect(find.text('Riattivare l\'account di lucia?'), findsOneWidget);
        await tester.tap(
          find.widgetWithText(FilledButton, 'Riattiva account'),
        );
        await tester.pumpAndSettle();
        expect(inviteApi.userEnabledCalls.last,
            (userId: 'u-off', enabled: true));
        expect(find.text('Account di lucia riattivato'), findsOneWidget);
        clearSnackBars(tester);

        // Riattiva disattivato scaduto.
        await openUserMenu(tester, 'u-exp');
        await tester.tap(find.text('Riattiva account'));
        await pumpBusy(tester);
        expect(
          find.text(
            'L\'account di vecchio è scaduto. Riattivandolo verrà rimossa la scadenza e l\'account diventerà permanente.',
          ),
          findsOneWidget,
        );
        await tester.tap(
          find.widgetWithText(FilledButton, 'Riattiva account'),
        );
        await tester.pumpAndSettle();
        expect(inviteApi.userEnabledCalls.last,
            (userId: 'u-exp', enabled: true));
        expect(find.text('Account di vecchio riattivato'), findsOneWidget);
        clearSnackBars(tester);

        // Errore.
        inviteApi.actionError =
            const ServerErrorException(403, {'Code': 'NotAllowed'});
        await openUserMenu(tester, 'u-active');
        await tester.tap(find.text('Disattiva account'));
        await pumpBusy(tester);
        await tester.tap(
          find.widgetWithText(FilledButton, 'Disattiva account'),
        );
        await tester.pumpAndSettle();
        expect(
          find.text('Operazione non consentita per questo account.'),
          findsOneWidget,
        );
      });
    });

    testWidgets('stale note su invites overview', (tester) async {
      final completer = Completer<void>();
      inviteApi.overviewValue = AdminInvitesOverview(
        invites: [sampleInvite(id: 'inv-1', code: 'KEEP1')],
        settings: const InviteSettings(
          publicUrl: 'https://wf.example.com',
          defaultTemplateMissing: false,
          expiryWarningHours: 24,
        ),
      );
      await pumpUsersTab(tester);
      await openInvitesSubtab(tester);
      expect(find.text('KEEP1'), findsOneWidget);

      inviteApi.listInvitesError = const ServerUnreachableException();
      inviteApi.actionError = const ServerUnreachableException();
      inviteApi.gate = completer;

      await openInviteMenu(tester, 'inv-1');
      await tester.tap(find.text('Revoca'));
      completer.complete();
      await tester.pumpAndSettle();

      expect(find.textContaining('Dati non aggiornati'), findsOneWidget);
      expect(find.text('KEEP1'), findsOneWidget);
    });
  });
}
