import 'dart:async';

import 'package:clock/clock.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:wonderflix/core/jellyfin/api_exception.dart';
import 'package:wonderflix/core/social/plugin_admin_models.dart';
import 'package:wonderflix/features/admin/account_admin_controllers.dart';
import 'package:wonderflix/features/admin/user_expiry_dialog.dart';
import 'package:wonderflix/features/auth/session_controller.dart';
import 'package:wonderflix/features/invites/invite_labels.dart';
import 'package:wonderflix/features/social/social_providers.dart';

import '../../support/admin_fakes.dart';
import '../../support/fake_session_controller.dart';
import '../../support/invite_fakes.dart';
import '../../support/pump_app.dart';

final _now = DateTime.utc(2026, 12, 19, 12);

void main() {
  late FakeInviteApi inviteApi;
  late FakeSessionController session;
  Future<UserExpiryDialogOutcome?>? result;

  setUp(() {
    inviteApi = FakeInviteApi();
    session = FakeSessionController(const SessionSignedIn(testAdmin));
    result = null;
  });

  Future<void> open(
    WidgetTester tester, {
    required AdminAccountUser user,
    Size surfaceSize = const Size(1440, 900),
  }) async {
    await pumpApp(
      tester,
      surfaceSize: surfaceSize,
      Scaffold(
        body: Builder(
          builder: (context) => TextButton(
            onPressed: () => result = showUserExpiryDialog(
              context,
              user: user,
            ),
            child: const Text('apri'),
          ),
        ),
      ),
      overrides: adminTestOverrides(
        FakeAdminApi(),
        session: session,
        inviteApi: inviteApi,
        features: const SocialFeatures(inbox: true, account: true, invites: true),
      ),
    );
    // Come nella scheda Utenti, che lo guarda: il controller resta vivo.
    ProviderScope.containerOf(
      tester.element(find.text('apri')),
    ).listen(accountUsersControllerProvider, (_, _) {});
    await tester.tap(find.text('apri'));
    await tester.pumpAndSettle();
  }

  Future<void> atNow(Future<void> Function() body) =>
      withClock(Clock.fixed(_now), body);

  testWidgets('mostra lo stato attuale: permanente', (tester) => atNow(() async {
        await open(
          tester,
          user: const AdminAccountUser(
            id: 'u3',
            name: 'lucia',
            isAdmin: false,
            enabled: true,
          ),
        );

        expect(find.text('Scadenza per lucia'), findsOneWidget);
        expect(find.text('Permanente (nessuna scadenza)'), findsWidgets);
        expect(find.byKey(const Key('user-expiry-reenable')), findsNothing);
      }));

  testWidgets('mostra lo stato attuale: scadenza futura',
      (tester) => atNow(() async {
            final expires = _now.add(const Duration(days: 5));
            final dateText = formatExpiryDate(
              expires,
              locale: const Locale('it'),
            );
            await open(
              tester,
              user: AdminAccountUser(
                id: 'u3',
                name: 'lucia',
                isAdmin: false,
                enabled: true,
                expiresAt: expires,
              ),
            );

            expect(find.textContaining('Scade tra 5 giorni'), findsWidgets);
            expect(find.textContaining(dateText), findsWidgets);
            expect(find.byKey(const Key('user-expiry-reenable')), findsNothing);
          }));

  testWidgets('mostra lo stato attuale: scaduto', (tester) => atNow(() async {
        final expired = _now.subtract(const Duration(days: 2));
        final dateText = formatExpiryDate(
          expired,
          locale: const Locale('it'),
        );
        await open(
          tester,
          user: AdminAccountUser(
            id: 'u4',
            name: 'vecchio',
            isAdmin: false,
            enabled: false,
            expiresAt: expired,
            expiredDisabled: true,
          ),
        );

        expect(find.textContaining('Scaduto'), findsWidgets);
        expect(find.textContaining(dateText), findsWidgets);
        // La data attuale è già nel passato: il checkbox compare solo dopo
        // aver scelto una scadenza futura.
        expect(find.byKey(const Key('user-expiry-reenable')), findsNothing);
      }));

  for (final days in [7, 30, 90]) {
    testWidgets('preset +$days giorni salva e chiude con saved',
        (tester) => atNow(() async {
              await open(
                tester,
                user: const AdminAccountUser(
                  id: 'u3',
                  name: 'lucia',
                  isAdmin: false,
                  enabled: true,
                ),
              );

              await tester.tap(find.byKey(Key('user-expiry-preset-$days')));
              await tester.pump();
              await tester.tap(find.byKey(const Key('user-expiry-submit')));
              await tester.pumpAndSettle();

              expect(inviteApi.userExpiryCalls, hasLength(1));
              final call = inviteApi.userExpiryCalls.single;
              expect(call.userId, 'u3');
              expect(call.expiresAt, _now.add(Duration(days: days)));
              expect(call.reEnable, isTrue);
              expect(await result, UserExpiryDialogOutcome.saved);
            }));
  }

  testWidgets('permanente rimuove la scadenza e chiude con cleared',
      (tester) => atNow(() async {
            await open(
              tester,
              user: AdminAccountUser(
                id: 'u3',
                name: 'lucia',
                isAdmin: false,
                enabled: true,
                expiresAt: _now.add(const Duration(days: 10)),
              ),
            );

            await tester.tap(find.byKey(const Key('user-expiry-permanent')));
            await tester.pump();
            await tester.tap(find.byKey(const Key('user-expiry-submit')));
            await tester.pumpAndSettle();

            final call = inviteApi.userExpiryCalls.single;
            expect(call.userId, 'u3');
            expect(call.expiresAt, isNull);
            expect(await result, UserExpiryDialogOutcome.cleared);
          }));

  testWidgets('scegli data e ora invia la data scelta in UTC',
      (tester) => atNow(() async {
            final expectedLocal = _now.toLocal().add(const Duration(days: 7));
            await open(
              tester,
              user: const AdminAccountUser(
                id: 'u3',
                name: 'lucia',
                isAdmin: false,
                enabled: true,
              ),
            );

            await tester.tap(find.byKey(const Key('user-expiry-pick-date')));
            await tester.pumpAndSettle();
            // Conferma la data proposta (7 giorni dopo adesso).
            await tester.tap(find.text('OK'));
            await tester.pumpAndSettle();
            // Conferma l'ora proposta.
            await tester.tap(find.text('OK'));
            await tester.pumpAndSettle();

            await tester.tap(find.byKey(const Key('user-expiry-submit')));
            await tester.pumpAndSettle();

            final call = inviteApi.userExpiryCalls.single;
            expect(call.userId, 'u3');
            expect(call.expiresAt, expectedLocal.toUtc());
            expect(await result, UserExpiryDialogOutcome.saved);
          }));

  testWidgets(
      'utente disattivato: riattiva visibile e spuntato di default con data futura',
      (tester) => atNow(() async {
            await open(
              tester,
              user: AdminAccountUser(
                id: 'u4',
                name: 'vecchio',
                isAdmin: false,
                enabled: false,
                expiresAt: _now.subtract(const Duration(days: 1)),
                expiredDisabled: true,
              ),
            );

            await tester.tap(find.byKey(const Key('user-expiry-preset-7')));
            await tester.pump();
            final checkboxFinder = find.byKey(const Key('user-expiry-reenable'));
            expect(checkboxFinder, findsOneWidget);
            expect(
              tester.widget<CheckboxListTile>(checkboxFinder).value,
              isTrue,
            );

            // Se si sceglie permanente, il checkbox scompare.
            await tester.tap(find.byKey(const Key('user-expiry-permanent')));
            await tester.pump();
            expect(checkboxFinder, findsNothing);

            // Risceglie +7 giorni, toglie la spunta e salva.
            await tester.tap(find.byKey(const Key('user-expiry-preset-7')));
            await tester.pump();
            await tester.tap(checkboxFinder);
            await tester.pump();
            expect(
              tester.widget<CheckboxListTile>(checkboxFinder).value,
              isFalse,
            );

            await tester.tap(find.byKey(const Key('user-expiry-submit')));
            await tester.pumpAndSettle();

            final call = inviteApi.userExpiryCalls.single;
            expect(call.userId, 'u4');
            expect(call.expiresAt, _now.add(const Duration(days: 7)));
            expect(call.reEnable, isFalse);
            expect(await result, UserExpiryDialogOutcome.saved);
          }));

  testWidgets('data nel passato mostra errore di validazione senza chiamate',
      (tester) => atNow(() async {
            await open(
              tester,
              user: AdminAccountUser(
                id: 'u4',
                name: 'vecchio',
                isAdmin: false,
                enabled: false,
                expiresAt: _now.subtract(const Duration(hours: 3)),
                expiredDisabled: true,
              ),
            );

            await tester.tap(find.byKey(const Key('user-expiry-submit')));
            await tester.pumpAndSettle();

            expect(find.text('Impostazioni non valide.'), findsOneWidget);
            expect(inviteApi.userExpiryCalls, isEmpty);
          }));

  testWidgets('errore del server resta visibile nel dialogo',
      (tester) => atNow(() async {
            inviteApi.actionError =
                const ServerErrorException(400, {'Code': 'NotAllowed'});
            await open(
              tester,
              user: const AdminAccountUser(
                id: 'u3',
                name: 'lucia',
                isAdmin: false,
                enabled: true,
              ),
            );

            await tester.tap(find.byKey(const Key('user-expiry-preset-7')));
            await tester.pump();
            await tester.tap(find.byKey(const Key('user-expiry-submit')));
            await tester.pumpAndSettle();

            expect(
              find.text('Operazione non consentita per questo account.'),
              findsOneWidget,
            );
            expect(find.byKey(const Key('user-expiry-submit')), findsOneWidget);
          }));

  testWidgets('durante la richiesta Esc non chiude il dialogo',
      (tester) => atNow(() async {
            inviteApi.gate = Completer<void>();
            await open(
              tester,
              user: const AdminAccountUser(
                id: 'u3',
                name: 'lucia',
                isAdmin: false,
                enabled: true,
              ),
            );

            await tester.tap(find.byKey(const Key('user-expiry-preset-7')));
            await tester.pump();
            await tester.tap(find.byKey(const Key('user-expiry-submit')));
            await tester.pump();
            await tester.sendKeyEvent(LogicalKeyboardKey.escape);
            await tester.pumpAndSettle();

            expect(find.byKey(const Key('user-expiry-submit')), findsOneWidget);

            inviteApi.gate!.complete();
            await tester.pumpAndSettle();
            expect(await result, UserExpiryDialogOutcome.saved);
          }));

  for (final size in const [Size(390, 844), Size(844, 390)]) {
    testWidgets(
      'telefono ${size.width.toInt()}x${size.height.toInt()}: nessun overflow',
      (tester) => atNow(() async {
        await open(
          tester,
          user: AdminAccountUser(
            id: 'u4',
            name: 'vecchio',
            isAdmin: false,
            enabled: false,
            expiresAt: _now.subtract(const Duration(days: 2)),
            expiredDisabled: true,
          ),
          surfaceSize: size,
        );
        await tester.tap(find.byKey(const Key('user-expiry-preset-30')));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
      }),
    );
  }
}
