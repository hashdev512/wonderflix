import 'dart:async';

import 'package:clock/clock.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:wonderflix/core/jellyfin/api_exception.dart';
import 'package:wonderflix/core/social/invite_models.dart';
import 'package:wonderflix/core/social/plugin_admin_models.dart';
import 'package:wonderflix/features/admin/invite_editor_dialog.dart';
import 'package:wonderflix/features/admin/invite_redemptions_dialog.dart';
import 'package:wonderflix/features/admin/invite_settings_dialog.dart';
import 'package:wonderflix/features/admin/invites_admin_controller.dart';
import 'package:wonderflix/features/auth/session_controller.dart';
import 'package:wonderflix/features/invites/invite_labels.dart';

import '../../support/admin_fakes.dart';
import '../../support/fake_session_controller.dart';
import '../../support/invite_fakes.dart';
import '../../support/pump_app.dart';

void main() {
  const users = [
    AdminAccountUser(
      id: '11111111222233334444555555555555',
      name: 'lucia',
      isAdmin: false,
      enabled: true,
    ),
    AdminAccountUser(
      id: 'aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee',
      name: 'mario',
      isAdmin: true,
      enabled: true,
    ),
    AdminAccountUser(
      id: '99999999888877776666555555555555',
      name: 'vecchio',
      isAdmin: false,
      enabled: false,
    ),
  ];

  final sampleInvite = AdminInvite(
    id: 'inv-42',
    code: 'serata-oro',
    label: 'Amici cinema',
    createdAt: DateTime.utc(2026, 12, 1, 10),
    expiresAt: DateTime.utc(2026, 12, 20, 18, 30),
    maxUses: 5,
    uses: 2,
    userDurationMinutes: 2880,
    templateUserId: '11111111222233334444555555555555',
    templateUserName: 'lucia',
    templateMissing: false,
    revoked: false,
    status: InviteStatus.active,
    redeemedBy: [
      InviteRedemption(
        userId: 'u-1',
        username: 'anna',
        redeemedAt: DateTime.utc(2026, 12, 5, 14, 15),
      ),
      InviteRedemption(
        userId: 'u-2',
        username: 'marco',
        redeemedAt: DateTime.utc(2026, 12, 6, 20, 45),
      ),
    ],
  );

  late FakeInviteApi inviteApi;
  late FakeSessionController session;

  setUp(() {
    inviteApi = FakeInviteApi()
      ..overviewValue = AdminInvitesOverview(
        invites: [sampleInvite],
        settings: const InviteSettings(
          publicUrl: 'https://wf.example.com/wonderflix',
          defaultTemplateUserId: '11111111222233334444555555555555',
          defaultTemplateUserName: 'lucia',
          defaultTemplateMissing: false,
          expiryWarningHours: 24,
        ),
      );
    session = FakeSessionController(const SessionSignedIn(testAdmin));
  });

  group('InvitesAdminController', () {
    ProviderContainer makeContainer() {
      final container = ProviderContainer.test(
        overrides: adminTestOverrides(
          FakeAdminApi(),
          session: session,
          inviteApi: inviteApi,
        ),
        retry: (_, _) => null,
      );
      container.listen(invitesAdminControllerProvider, (_, _) {});
      return container;
    }

    test('reads overview on open', () async {
      final container = makeContainer();
      await pumpEventQueue();

      final data = container.read(invitesAdminControllerProvider);
      expect(data.value?.invites.single.code, 'serata-oro');
      expect(data.value?.settings.expiryWarningHours, 24);
      expect(inviteApi.calls, ['listInvites']);
    });

    test('CRUD and updateSettings refresh overview', () async {
      final container = makeContainer();
      await pumpEventQueue();
      final ctrl = container.read(invitesAdminControllerProvider.notifier);

      final created = await ctrl.createInvite(
        const CreateInviteInput(code: 'nuovo', label: 'Test', maxUses: 3),
      );
      expect(created.code, 'nuovo');

      final updated = await ctrl.updateInvite(
        created.id,
        const UpdateInviteInput(
          code: 'nuovo-2',
          label: 'Modificato',
          maxUses: 10,
          revoked: false,
        ),
      );
      expect(updated.code, 'nuovo-2');

      final settings = await ctrl.updateSettings(
        const UpdateInviteSettingsInput(
          publicUrl: 'https://new.example.com',
          defaultTemplateUserId: '11111111222233334444555555555555',
          expiryWarningHours: 48,
        ),
      );
      expect(settings.expiryWarningHours, 48);

      await ctrl.deleteInvite(created.id);

      expect(
        container.read(invitesAdminControllerProvider).value!.invites.map((i) => i.id),
        ['inv-42'],
      );
      expect(
        container.read(invitesAdminControllerProvider).value!.settings.expiryWarningHours,
        48,
      );
      expect(inviteApi.calls.where((c) => c == 'listInvites').length, greaterThanOrEqualTo(5));
    });

    test('setRevoked preserves all existing fields', () async {
      final container = makeContainer();
      await pumpEventQueue();

      final updated = await container
          .read(invitesAdminControllerProvider.notifier)
          .setRevoked(sampleInvite, revoked: true);

      expect(updated.revoked, isTrue);
      final (id, input) = inviteApi.updateCalls.single;
      expect(id, sampleInvite.id);
      expect(input.code, sampleInvite.code);
      expect(input.label, sampleInvite.label);
      expect(input.expiresAt, sampleInvite.expiresAt);
      expect(input.maxUses, sampleInvite.maxUses);
      expect(input.userDurationMinutes, sampleInvite.userDurationMinutes);
      expect(input.templateUserId, sampleInvite.templateUserId);
      expect(input.revoked, isTrue);
    });

    test('403 rethrows and triggers refreshUser', () async {
      final container = makeContainer();
      await pumpEventQueue();
      inviteApi.actionError = const ForbiddenException();

      await expectLater(
        container
            .read(invitesAdminControllerProvider.notifier)
            .deleteInvite('inv-42'),
        throwsA(isA<ForbiddenException>()),
      );
      expect(session.refreshUserCalls, 1);
    });
  });

  group('InviteEditorDialog', () {
    Future<Future<AdminInvite?> Function()> mountEditor(
      WidgetTester tester, {
      AdminInvite? existing,
      List<AdminAccountUser> availableUsers = users,
      Size surfaceSize = const Size(1440, 900),
    }) async {
      Future<AdminInvite?>? pending;
      await pumpApp(
        tester,
        surfaceSize: surfaceSize,
        Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () {
                pending = showInviteEditorDialog(
                  context,
                  existing: existing,
                  users: availableUsers,
                );
              },
              child: const Text('apri'),
            ),
          ),
        ),
        overrides: adminTestOverrides(
          FakeAdminApi(),
          session: session,
          inviteApi: inviteApi,
        ),
      );
      ProviderScope.containerOf(
        tester.element(find.text('apri')),
      ).listen(invitesAdminControllerProvider, (_, _) {});
      await tester.tap(find.text('apri'));
      await tester.pumpAndSettle();
      return () => pending!;
    }

    testWidgets('create mode: blank code, 24h preset, duration conversion, template', (
      tester,
    ) async {
      final fixedNow = DateTime.utc(2026, 12, 10, 12, 0);
      await withClock(Clock.fixed(fixedNow), () async {
        final getResult = await mountEditor(tester);

        expect(find.text('Nuovo invito'), findsOneWidget);
        expect(find.byKey(const Key('invite-editor-revoked')), findsNothing);

        await tester.enterText(
          find.byKey(const Key('invite-editor-label')),
          'Weekend',
        );
        await tester.tap(find.byKey(const Key('invite-editor-expiry-24h')));
        await tester.pumpAndSettle();

        // Enable temporary account expiry: 3 hours -> 180 minutes.
        await tester.tap(find.byKey(const Key('invite-editor-account-expiry-switch')));
        await tester.pumpAndSettle();
        await tester.enterText(
          find.byKey(const Key('invite-editor-duration-value')),
          '3',
        );
        await tester.tap(find.byKey(const Key('invite-editor-duration-unit')));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Ore').last);
        await tester.pumpAndSettle();

        // Choose template user lucia.
        await tester.tap(find.byKey(const Key('invite-editor-template')));
        await tester.pumpAndSettle();
        await tester.tap(find.text('lucia').last);
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const Key('invite-editor-submit')));
        await tester.pumpAndSettle();

        final input = inviteApi.createCalls.single;
        expect(input.code, isNull);
        expect(input.label, 'Weekend');
        expect(input.expiresAt, fixedNow.add(const Duration(hours: 24)));
        expect(input.maxUses, 1);
        expect(input.userDurationMinutes, 180);
        expect(input.templateUserId, '11111111222233334444555555555555');
        expect((await getResult())?.id, isNotEmpty);
      });
    });

    testWidgets('randomize generates 12-char slug from safe alphabet', (tester) async {
      await mountEditor(tester);

      await tester.tap(find.byKey(const Key('invite-editor-randomize')));
      await tester.pump();

      final field = tester.widget<TextField>(
        find.byKey(const Key('invite-editor-code')),
      );
      final code = field.controller!.text;
      expect(code, matches(RegExp(r'^[abcdefghjkmnpqrstuvwxyz23456789]{12}$')));
    });

    testWidgets('unlimited max uses and days conversion', (tester) async {
      await mountEditor(tester);

      await tester.tap(find.byKey(const Key('invite-editor-uses-unlimited')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('invite-editor-max-uses')), findsNothing);

      await tester.tap(find.byKey(const Key('invite-editor-account-expiry-switch')));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const Key('invite-editor-duration-value')),
        '2',
      );
      // Default unit is days -> 2880 minutes.
      await tester.tap(find.byKey(const Key('invite-editor-submit')));
      await tester.pumpAndSettle();

      final input = inviteApi.createCalls.single;
      expect(input.maxUses, isNull);
      expect(input.userDurationMinutes, 2880);
    });

    testWidgets('edit mode pre-fills fields and decomposes days/hours/minutes', (
      tester,
    ) async {
      // Days: 2880 -> 2 Giorni.
      final getResult = await mountEditor(tester, existing: sampleInvite);

      expect(find.text('Modifica invito'), findsOneWidget);
      expect(
        tester.widget<TextField>(find.byKey(const Key('invite-editor-code'))).controller!.text,
        'serata-oro',
      );
      expect(
        tester.widget<TextField>(find.byKey(const Key('invite-editor-label'))).controller!.text,
        'Amici cinema',
      );
      expect(
        tester.widget<TextField>(find.byKey(const Key('invite-editor-max-uses'))).controller!.text,
        '5',
      );
      expect(
        tester.widget<TextField>(find.byKey(const Key('invite-editor-duration-value'))).controller!.text,
        '2',
      );
      expect(find.text('Giorni'), findsOneWidget);

      await tester.tap(find.byKey(const Key('invite-editor-revoked')));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('invite-editor-submit')));
      await tester.pumpAndSettle();

      final (id, input) = inviteApi.updateCalls.single;
      expect(id, 'inv-42');
      expect(input.revoked, isTrue);
      expect(input.userDurationMinutes, 2880);
      expect((await getResult())?.revoked, isTrue);
    });

    testWidgets('edit mode decomposes hours and minutes accurately', (tester) async {
      final hoursInvite = AdminInvite(
        id: 'inv-h',
        code: 'ore-3',
        createdAt: DateTime.utc(2026, 12, 1),
        uses: 0,
        userDurationMinutes: 180,
        templateMissing: false,
        revoked: false,
        status: InviteStatus.active,
      );
      await mountEditor(tester, existing: hoursInvite);
      expect(
        tester.widget<TextField>(find.byKey(const Key('invite-editor-duration-value'))).controller!.text,
        '3',
      );
      expect(find.text('Ore'), findsOneWidget);

      await tester.tap(find.text('Annulla'));
      await tester.pumpAndSettle();

      final minutesInvite = AdminInvite(
        id: 'inv-m',
        code: 'min-90',
        createdAt: DateTime.utc(2026, 12, 1),
        uses: 0,
        userDurationMinutes: 90,
        templateMissing: false,
        revoked: false,
        status: InviteStatus.active,
      );
      await pumpApp(
        tester,
        Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () => showInviteEditorDialog(
                context,
                existing: minutesInvite,
                users: users,
              ),
              child: const Text('apri-min'),
            ),
          ),
        ),
        overrides: adminTestOverrides(
          FakeAdminApi(),
          session: session,
          inviteApi: inviteApi,
        ),
      );
      await tester.tap(find.text('apri-min'));
      await tester.pumpAndSettle();
      expect(
        tester.widget<TextField>(find.byKey(const Key('invite-editor-duration-value'))).controller!.text,
        '90',
      );
      expect(find.text('Minuti'), findsOneWidget);
    });

    testWidgets('deleted template user does not assert and dashed ID normalizes', (
      tester,
    ) async {
      final deletedTemplate = AdminInvite(
        id: 'inv-del',
        code: 'modello-perso',
        createdAt: DateTime.utc(2026, 12, 1),
        uses: 0,
        templateUserId: 'deadbeefdeadbeefdeadbeefdeadbeef',
        templateUserName: 'ExModello',
        templateMissing: true,
        revoked: false,
        status: InviteStatus.active,
      );
      await mountEditor(tester, existing: deletedTemplate);
      expect(tester.takeException(), isNull);
      expect(find.text('ExModello'), findsOneWidget);

      await tester.tap(find.text('Annulla'));
      await tester.pumpAndSettle();

      // Dashed ID matching non-dashed user.id in list must not assert.
      final dashedTemplate = AdminInvite(
        id: 'inv-dash',
        code: 'modello-dash',
        createdAt: DateTime.utc(2026, 12, 1),
        uses: 0,
        templateUserId: '11111111-2222-3333-4444-555555555555',
        templateUserName: 'lucia',
        templateMissing: false,
        revoked: false,
        status: InviteStatus.active,
      );
      await pumpApp(
        tester,
        Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () => showInviteEditorDialog(
                context,
                existing: dashedTemplate,
                users: users,
              ),
              child: const Text('apri-dash'),
            ),
          ),
        ),
        overrides: adminTestOverrides(
          FakeAdminApi(),
          session: session,
          inviteApi: inviteApi,
        ),
      );
      await tester.tap(find.text('apri-dash'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.text('lucia'), findsOneWidget);
    });

    testWidgets('deleted template user without name uses fallback label', (tester) async {
      final deletedNoName = AdminInvite(
        id: 'inv-del-noname',
        code: 'modello-null',
        createdAt: DateTime.utc(2026, 12, 1),
        uses: 0,
        templateUserId: '00001111222233334444555566667777',
        templateMissing: true,
        revoked: false,
        status: InviteStatus.active,
      );
      await mountEditor(tester, existing: deletedNoName);
      expect(tester.takeException(), isNull);
      expect(find.text('Modello non più disponibile'), findsOneWidget);
    });

    testWidgets('inline error mapping for CodeTaken, InvalidCode, InvalidSettings', (
      tester,
    ) async {
      await mountEditor(tester);

      inviteApi.actionError = const ServerErrorException(409, {'Code': 'CodeTaken'});
      await tester.enterText(find.byKey(const Key('invite-editor-code')), 'dup');
      await tester.tap(find.byKey(const Key('invite-editor-submit')));
      await tester.pumpAndSettle();
      expect(
        tester.widget<TextField>(find.byKey(const Key('invite-editor-code'))).decoration!.errorText,
        'Questo codice esiste già.',
      );

      inviteApi.actionError = const ServerErrorException(400, {'Code': 'InvalidCode'});
      await tester.tap(find.byKey(const Key('invite-editor-submit')));
      await tester.pumpAndSettle();
      expect(
        tester.widget<TextField>(find.byKey(const Key('invite-editor-code'))).decoration!.errorText,
        'Codice non valido.',
      );

      inviteApi.actionError = const ServerErrorException(400, {'Code': 'InvalidSettings'});
      await tester.tap(find.byKey(const Key('invite-editor-submit')));
      await tester.pumpAndSettle();
      expect(find.text('Impostazioni non valide.'), findsOneWidget);
    });

    testWidgets('edit mode rejects blank code and create mode rejects duration < 5 min', (
      tester,
    ) async {
      await mountEditor(tester, existing: sampleInvite);
      await tester.enterText(find.byKey(const Key('invite-editor-code')), '   ');
      await tester.tap(find.byKey(const Key('invite-editor-submit')));
      await tester.pumpAndSettle();
      expect(inviteApi.updateCalls, isEmpty);
      expect(
        tester.widget<TextField>(find.byKey(const Key('invite-editor-code'))).decoration!.errorText,
        'Codice non valido.',
      );

      await tester.tap(find.text('Annulla'));
      await tester.pumpAndSettle();

      await pumpApp(
        tester,
        Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () => showInviteEditorDialog(context, users: users),
              child: const Text('apri-create'),
            ),
          ),
        ),
        overrides: adminTestOverrides(
          FakeAdminApi(),
          session: session,
          inviteApi: inviteApi,
        ),
      );
      await tester.tap(find.text('apri-create'));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('invite-editor-account-expiry-switch')));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const Key('invite-editor-duration-value')), '4');
      await tester.tap(find.byKey(const Key('invite-editor-duration-unit')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Minuti').last);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('invite-editor-submit')));
      await tester.pumpAndSettle();
      expect(inviteApi.createCalls, isEmpty);
      expect(
        tester.widget<TextField>(find.byKey(const Key('invite-editor-duration-value'))).decoration!.errorText,
        'Impostazioni non valide.',
      );
    });

    testWidgets('Esc does not close while submit is in flight', (tester) async {
      final gate = Completer<void>();
      inviteApi.gate = gate;
      final getResult = await mountEditor(tester);

      await tester.tap(find.byKey(const Key('invite-editor-submit')));
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('invite-editor-submit')), findsOneWidget);

      gate.complete();
      await tester.pumpAndSettle();
      expect(await getResult(), isNotNull);
    });

    for (final size in const [Size(390, 844), Size(844, 390)]) {
      testWidgets('compact ${size.width.toInt()}x${size.height.toInt()} has no overflow', (
        tester,
      ) async {
        await mountEditor(tester, existing: sampleInvite, surfaceSize: size);
        expect(tester.takeException(), isNull);
      });
    }
  });

  group('InviteSettingsDialog', () {
    Future<Future<InviteSettings?> Function()> mountSettings(
      WidgetTester tester, {
      required InviteSettings settings,
      Size surfaceSize = const Size(1440, 900),
    }) async {
      Future<InviteSettings?>? pending;
      await pumpApp(
        tester,
        surfaceSize: surfaceSize,
        Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () {
                pending = showInviteSettingsDialog(
                  context,
                  settings: settings,
                  users: users,
                );
              },
              child: const Text('apri-settings'),
            ),
          ),
        ),
        overrides: adminTestOverrides(
          FakeAdminApi(),
          session: session,
          inviteApi: inviteApi,
        ),
      );
      ProviderScope.containerOf(
        tester.element(find.text('apri-settings')),
      ).listen(invitesAdminControllerProvider, (_, _) {});
      await tester.tap(find.text('apri-settings'));
      await tester.pumpAndSettle();
      return () => pending!;
    }

    testWidgets('valid save calls updateSettings and pops result', (tester) async {
      final getResult = await mountSettings(
        tester,
        settings: const InviteSettings(
          publicUrl: 'https://old.example.com',
          defaultTemplateUserId: '11111111-2222-3333-4444-555555555555',
          defaultTemplateUserName: 'lucia',
          defaultTemplateMissing: false,
          expiryWarningHours: 24,
        ),
      );
      expect(tester.takeException(), isNull);

      await tester.enterText(
        find.byKey(const Key('invite-settings-public-url')),
        'https://wf.example.com/wonderflix',
      );
      await tester.enterText(
        find.byKey(const Key('invite-settings-warning-hours')),
        '72',
      );
      await tester.tap(find.byKey(const Key('invite-settings-submit')));
      await tester.pumpAndSettle();

      final call = inviteApi.settingsCalls.single;
      expect(call.publicUrl, 'https://wf.example.com/wonderflix');
      expect(call.defaultTemplateUserId, '11111111222233334444555555555555');
      expect(call.expiryWarningHours, 72);
      expect((await getResult())?.expiryWarningHours, 72);
    });

    testWidgets('rejects invalid warning hours client-side', (tester) async {
      await mountSettings(
        tester,
        settings: const InviteSettings(
          publicUrl: '',
          defaultTemplateMissing: false,
          expiryWarningHours: 24,
        ),
      );

      await tester.enterText(
        find.byKey(const Key('invite-settings-warning-hours')),
        '169',
      );
      await tester.tap(find.byKey(const Key('invite-settings-submit')));
      await tester.pumpAndSettle();

      expect(inviteApi.settingsCalls, isEmpty);
      expect(
        tester.widget<TextField>(find.byKey(const Key('invite-settings-warning-hours'))).decoration!.errorText,
        'Impostazioni non valide.',
      );
    });

    testWidgets('deleted default template user does not assert', (tester) async {
      await mountSettings(
        tester,
        settings: const InviteSettings(
          publicUrl: '',
          defaultTemplateUserId: 'deadbeefdeadbeefdeadbeefdeadbeef',
          defaultTemplateMissing: true,
          expiryWarningHours: 12,
        ),
      );
      expect(tester.takeException(), isNull);
      expect(find.text('Modello non più disponibile'), findsOneWidget);
    });

    testWidgets('Esc does not close while saving', (tester) async {
      final gate = Completer<void>();
      inviteApi.gate = gate;
      final getResult = await mountSettings(
        tester,
        settings: const InviteSettings(
          publicUrl: '',
          defaultTemplateMissing: false,
          expiryWarningHours: 24,
        ),
      );

      await tester.tap(find.byKey(const Key('invite-settings-submit')));
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('invite-settings-submit')), findsOneWidget);

      gate.complete();
      await tester.pumpAndSettle();
      expect(await getResult(), isNotNull);
    });
  });

  group('InviteRedemptionsDialog', () {
    testWidgets('empty state', (tester) async {
      final emptyInvite = AdminInvite(
        id: 'inv-empty',
        code: 'vuoto',
        createdAt: DateTime.utc(2026, 12, 1),
        uses: 0,
        templateMissing: false,
        revoked: false,
        status: InviteStatus.active,
      );
      await pumpApp(
        tester,
        Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () => showInviteRedemptionsDialog(
                context,
                invite: emptyInvite,
              ),
              child: const Text('apri-redemptions'),
            ),
          ),
        ),
      );
      await tester.tap(find.text('apri-redemptions'));
      await tester.pumpAndSettle();

      expect(find.text('Utilizzi'), findsOneWidget);
      expect(find.text('Nessun account creato con questo invito.'), findsOneWidget);
    });

    testWidgets('populated state renders usernames and formatted dates', (tester) async {
      await pumpApp(
        tester,
        Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () => showInviteRedemptionsDialog(
                context,
                invite: sampleInvite,
              ),
              child: const Text('apri-redemptions'),
            ),
          ),
        ),
      );
      await tester.tap(find.text('apri-redemptions'));
      await tester.pumpAndSettle();

      expect(find.text('anna'), findsOneWidget);
      expect(find.text('marco'), findsOneWidget);
      expect(
        find.text(
          formatExpiryDate(
            sampleInvite.redeemedBy[0].redeemedAt,
            locale: const Locale('it'),
          ),
        ),
        findsOneWidget,
      );
      expect(
        find.text(
          formatExpiryDate(
            sampleInvite.redeemedBy[1].redeemedAt,
            locale: const Locale('it'),
          ),
        ),
        findsOneWidget,
      );
    });
  });
}
