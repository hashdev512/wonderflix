import 'dart:io';
import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:logging/logging.dart';
import 'package:wonderflix/core/jellyfin/api_exception.dart';
import 'package:wonderflix/core/jellyfin/jellyfin_http.dart';
import 'package:wonderflix/core/social/account_models.dart';
import 'package:wonderflix/core/social/invite_api.dart';
import 'package:wonderflix/core/social/invite_models.dart';
import 'package:wonderflix/core/social/plugin_admin_api.dart';
import 'package:wonderflix/features/invites/invite_labels.dart';
import 'package:wonderflix/l10n/gen/app_localizations.dart';

import '../../support/fake_adapter.dart';
import '../../support/test_data.dart';

void main() {
  setUpAll(() => initializeDateFormatting());

  late FakeAdapter adapter;
  late InviteApi api;

  setUp(() {
    adapter = FakeAdapter((_) => const FakeResponse(204));
    api = InviteApi(JellyfinHttp(
        baseUrl: testServerUrl, clientInfo: testClientInfo, adapter: adapter));
  });

  Matcher fails(InviteFailure failure) => throwsA(
      isA<InviteException>().having((e) => e.failure, 'failure', failure));

  group('InviteModels', () {
    test('InviteStatus.fromWire riconosce i 4 stati e ripiega su revoked', () {
      expect(InviteStatus.fromWire('Active'), InviteStatus.active);
      expect(InviteStatus.fromWire('Expired'), InviteStatus.expired);
      expect(InviteStatus.fromWire('Exhausted'), InviteStatus.exhausted);
      expect(InviteStatus.fromWire('Revoked'), InviteStatus.revoked);
      expect(InviteStatus.fromWire('FutureState'), InviteStatus.revoked);
      expect(InviteStatus.fromWire(null), InviteStatus.revoked);
    });

    test('PublicInvite, RedeemInviteResult e AdminInvitesOverview dal JSON',
        () {
      final pub = PublicInvite.fromJson({
        'Code': 'VIP-1',
        'LinkExpiresAt': '2026-12-31T23:59:59+00:00',
        'UserDurationMinutes': 10080,
        'Channels': {'Discord': true, 'Email': false},
        'MinPasswordLength': 8,
      });
      expect(pub.code, 'VIP-1');
      expect(pub.linkExpiresAt, DateTime.utc(2026, 12, 31, 23, 59, 59));
      expect(pub.userDurationMinutes, 10080);
      expect(pub.channels.discord, isTrue);
      expect(pub.channels.email, isFalse);
      expect(pub.channels.isAvailable(AccountChannel.discord), isTrue);
      expect(pub.channels.isAvailable(AccountChannel.email), isFalse);
      expect(pub.minPasswordLength, 8);

      final redeemed = RedeemInviteResult.fromJson({
        'UserId': 'u42',
        'Username': 'alice',
        'ExpiresAt': '2027-01-07T12:00:00+02:00',
      });
      expect(redeemed.userId, 'u42');
      expect(redeemed.username, 'alice');
      expect(redeemed.expiresAt, DateTime.utc(2027, 1, 7, 10));

      final overview = AdminInvitesOverview.fromJson({
        'Invites': [
          {
            'Id': 'inv1',
            'Code': 'SPRING',
            'Label': 'Amici',
            'CreatedAt': '2026-12-01T10:00:00Z',
            'ExpiresAt': '2026-12-31T10:00:00Z',
            'MaxUses': 5,
            'Uses': 1,
            'UserDurationMinutes': 4320,
            'TemplateUserId': 'tpl1',
            'TemplateUserName': 'BaseUser',
            'TemplateMissing': false,
            'Revoked': false,
            'Status': 'Active',
            'RedeemedBy': [
              {
                'UserId': 'u9',
                'Username': 'bob',
                'RedeemedAt': '2026-12-02T11:30:00Z',
              },
            ],
          },
        ],
        'Settings': {
          'PublicUrl': 'https://wf.example.com/wonderflix',
          'DefaultTemplateUserId': 'tpl1',
          'DefaultTemplateUserName': 'BaseUser',
          'DefaultTemplateMissing': true,
          'ExpiryWarningHours': 48,
        },
      });
      final invite = overview.invites.single;
      expect(invite.id, 'inv1');
      expect(invite.code, 'SPRING');
      expect(invite.label, 'Amici');
      expect(invite.createdAt, DateTime.utc(2026, 12, 1, 10));
      expect(invite.expiresAt, DateTime.utc(2026, 12, 31, 10));
      expect(invite.maxUses, 5);
      expect(invite.uses, 1);
      expect(invite.userDurationMinutes, 4320);
      expect(invite.templateUserId, 'tpl1');
      expect(invite.templateUserName, 'BaseUser');
      expect(invite.templateMissing, isFalse);
      expect(invite.revoked, isFalse);
      expect(invite.status, InviteStatus.active);
      expect(invite.redeemedBy.single.userId, 'u9');
      expect(invite.redeemedBy.single.username, 'bob');
      expect(invite.redeemedBy.single.redeemedAt, DateTime.utc(2026, 12, 2, 11, 30));

      expect(overview.settings.publicUrl, 'https://wf.example.com/wonderflix');
      expect(overview.settings.defaultTemplateUserId, 'tpl1');
      expect(overview.settings.defaultTemplateUserName, 'BaseUser');
      expect(overview.settings.defaultTemplateMissing, isTrue);
      expect(overview.settings.expiryWarningHours, 48);
    });

    test('Input toJson serializza le date in UTC ISO-8601', () {
      final local = DateTime.utc(2026, 12, 25, 18, 30).toLocal();
      final create = CreateInviteInput(
        code: 'XMAS',
        label: 'Natale',
        expiresAt: local,
        maxUses: 3,
        userDurationMinutes: 1440,
        templateUserId: 'tpl1',
      ).toJson();
      expect(create['ExpiresAt'], '2026-12-25T18:30:00.000Z');
      expect(create['Code'], 'XMAS');
      expect(create['MaxUses'], 3);

      final update = UpdateInviteInput(
        code: 'XMAS2',
        expiresAt: local,
        revoked: true,
      ).toJson();
      expect(update['Code'], 'XMAS2');
      expect(update['ExpiresAt'], '2026-12-25T18:30:00.000Z');
      expect(update['MaxUses'], isNull);
      expect(update['Revoked'], isTrue);

      final settings = const UpdateInviteSettingsInput(
        publicUrl: 'https://wf.example.com',
        defaultTemplateUserId: 'tpl2',
        expiryWarningHours: 12,
      ).toJson();
      expect(settings, {
        'PublicUrl': 'https://wf.example.com',
        'DefaultTemplateUserId': 'tpl2',
        'ExpiryWarningHours': 12,
      });
    });
  });

  group('InviteApi public', () {
    test('getPublicInvite codifica il codice e trimma spazi', () async {
      adapter.handler = (_) => const FakeResponse(200, {
            'Code': 'ab/c+1',
            'LinkExpiresAt': null,
            'UserDurationMinutes': null,
            'Channels': {'Discord': false, 'Email': true},
            'MinPasswordLength': 6,
          });

      final info = await api.getPublicInvite('  ab/c+1  ');

      expect(adapter.requests.single.method, 'GET');
      expect(
        adapter.requests.single.path,
        '/WonderFlixWatchParty/Invites/Public/ab%2Fc%2B1',
      );
      expect(info.code, 'ab/c+1');
      expect(info.channels.email, isTrue);
    });

    test('redeemInvite codifica il codice e manda il payload completo',
        () async {
      adapter.handler = (_) => const FakeResponse(201, {
            'UserId': 'u10',
            'Username': 'carla',
            'ExpiresAt': null,
          });

      final result = await api.redeemInvite(
        ' a/b c ',
        username: 'carla',
        password: 'password123',
        email: 'carla@example.com',
        discord: 'carla_d',
        language: 'it',
      );

      final request = adapter.requests.single;
      expect(request.method, 'POST');
      expect(request.path,
          '/WonderFlixWatchParty/Invites/Public/a%2Fb%20c/Redeem');
      expect(request.data, {
        'Username': 'carla',
        'Password': 'password123',
        'Email': 'carla@example.com',
        'Discord': 'carla_d',
        'Language': 'it',
      });
      expect(result.userId, 'u10');
      expect(result.username, 'carla');
      expect(result.expiresAt, isNull);
    });

    test('errori pubblici: mappa tutti i Code e distingue 502/503 proxy',
        () async {
      final cases = <(int, Object?, InviteFailure)>[
        (404, null, InviteFailure.unavailable),
        (400, {'Code': 'InvalidInvite'}, InviteFailure.invalidInvite),
        (400, {'Code': 'InvalidUsername'}, InviteFailure.invalidUsername),
        (400, {'Code': 'WeakPassword'}, InviteFailure.weakPassword),
        (400, {'Code': 'InvalidEmail'}, InviteFailure.invalidEmail),
        (400, {'Code': 'InvalidDiscord'}, InviteFailure.invalidDiscord),
        (400, {'Code': 'MemberNotFound'}, InviteFailure.memberNotFound),
        (400, {'Code': 'Invalid'}, InviteFailure.invalid),
        (400, {'title': 'ASP.NET error'}, InviteFailure.invalid),
        (401, null, InviteFailure.invalid),
        (403, {'Code': 'NotAllowed'}, InviteFailure.invalid),
        (409, {'Code': 'UsernameTaken'}, InviteFailure.usernameTaken),
        (409, {'Code': 'TemplateMissing'}, InviteFailure.templateMissing),
        (409, {'Code': 'Other'}, InviteFailure.invalid),
        (410, {'Code': 'InviteExpired'}, InviteFailure.inviteExpired),
        (410, {'Code': 'InviteExhausted'}, InviteFailure.inviteExhausted),
        (410, {'Code': 'InviteRevoked'}, InviteFailure.inviteRevoked),
        (410, null, InviteFailure.invalid),
        (429, {'Code': 'RateLimited'}, InviteFailure.rateLimited),
        (429, null, InviteFailure.rateLimited),
        (502, {'Code': 'SendFailed'}, InviteFailure.sendFailed),
        (503, {'Code': 'ChannelOff'}, InviteFailure.channelOff),
        // Proxy 502/503 senza Code: rete, non errore applicativo del plugin.
        (502, null, InviteFailure.network),
        (503, null, InviteFailure.network),
        (500, null, InviteFailure.network),
      ];
      for (final (status, body, failure) in cases) {
        adapter.handler = (_) => FakeResponse(status, body);
        await expectLater(
          api.getPublicInvite('CODE'),
          fails(failure),
          reason: '$status $body',
        );
      }
    });

    test('rete assente e risposta malformata diventano InviteFailure.network',
        () async {
      adapter.handler = (_) => throw const SocketException('giù');
      await expectLater(api.getPublicInvite('CODE'), fails(InviteFailure.network));

      adapter.handler = (_) => const FakeResponse(200, ['non una mappa']);
      await expectLater(api.getPublicInvite('CODE'), fails(InviteFailure.network));

      adapter.handler = (_) => const FakeResponse(200, {
            'Code': 'CODE',
            'Channels': 'no',
            'MinPasswordLength': 6,
          });
      await expectLater(api.getPublicInvite('CODE'), fails(InviteFailure.network));
    });

    test('esiti previsti pubblici (incluso 410) loggano INFO', () async {
      final records = <LogRecord>[];
      Logger.root.level = Level.ALL;
      final sub = Logger.root.onRecord.listen(records.add);
      addTearDown(sub.cancel);

      for (final status in [400, 403, 404, 409, 410, 429, 502, 503, 500]) {
        adapter.handler = (_) => FakeResponse(status);
        await expectLater(
          api.getPublicInvite('CODE'),
          throwsA(isA<InviteException>()),
        );
      }

      expect([
        for (final r in records)
          if (r.loggerName == 'http') r.level,
      ], [...List.filled(8, Level.INFO), Level.WARNING]);
    });
  });

  group('InviteApi admin', () {
    Map<String, dynamic> inviteJson([String id = 'inv1']) => {
          'Id': id,
          'Code': 'ABC123',
          'Label': null,
          'CreatedAt': '2026-12-01T10:00:00Z',
          'ExpiresAt': null,
          'MaxUses': null,
          'Uses': 0,
          'UserDurationMinutes': null,
          'TemplateUserId': null,
          'TemplateUserName': null,
          'TemplateMissing': false,
          'Revoked': false,
          'Status': 'Active',
          'RedeemedBy': const <Map<String, dynamic>>[],
        };

    Map<String, dynamic> settingsJson() => {
          'PublicUrl': '',
          'DefaultTemplateUserId': null,
          'DefaultTemplateUserName': null,
          'DefaultTemplateMissing': false,
          'ExpiryWarningHours': 24,
        };

    test('tutte le rotte admin usano metodo, path e corpo attesi', () async {
      adapter.handler = (options) {
        if (options.method == 'GET') {
          return FakeResponse(
            200,
            {'Invites': [inviteJson()], 'Settings': settingsJson()},
          );
        }
        if (options.path.endsWith('/Settings')) {
          return FakeResponse(200, settingsJson());
        }
        if (options.method == 'POST' || options.path.endsWith('/inv1')) {
          return options.method == 'DELETE'
              ? const FakeResponse(204)
              : FakeResponse(options.method == 'POST' ? 201 : 200, inviteJson());
        }
        return const FakeResponse(204);
      };

      await api.listInvites();
      final expiry = DateTime.utc(2027, 1, 1, 12);
      await api.createInvite(
        CreateInviteInput(code: 'NEW', maxUses: 2, expiresAt: expiry),
      );
      await api.updateInvite(
        'inv1',
        UpdateInviteInput(code: 'UPD', revoked: true, expiresAt: expiry),
      );
      await api.deleteInvite('inv1');
      await api.updateSettings(
        const UpdateInviteSettingsInput(
          publicUrl: 'https://wf.example.com',
          defaultTemplateUserId: 'tpl1',
          expiryWarningHours: 12,
        ),
      );
      await api.setUserExpiry('u1', expiresAt: expiry, reEnable: false);
      await api.setUserEnabled('u1', enabled: false);

      expect(adapter.requests[0].method, 'GET');
      expect(adapter.requests[0].path, '/WonderFlixWatchParty/Invites/Admin');

      expect(adapter.requests[1].method, 'POST');
      expect(adapter.requests[1].path, '/WonderFlixWatchParty/Invites/Admin');
      expect((adapter.requests[1].data as Map)['Code'], 'NEW');
      expect(
        (adapter.requests[1].data as Map)['ExpiresAt'],
        '2027-01-01T12:00:00.000Z',
      );

      expect(adapter.requests[2].method, 'PUT');
      expect(
        adapter.requests[2].path,
        '/WonderFlixWatchParty/Invites/Admin/inv1',
      );
      expect((adapter.requests[2].data as Map)['Revoked'], isTrue);

      expect(adapter.requests[3].method, 'DELETE');
      expect(
        adapter.requests[3].path,
        '/WonderFlixWatchParty/Invites/Admin/inv1',
      );

      expect(adapter.requests[4].method, 'PUT');
      expect(
        adapter.requests[4].path,
        '/WonderFlixWatchParty/Invites/Admin/Settings',
      );
      expect(adapter.requests[4].data, {
        'PublicUrl': 'https://wf.example.com',
        'DefaultTemplateUserId': 'tpl1',
        'ExpiryWarningHours': 12,
      });

      expect(adapter.requests[5].method, 'PUT');
      expect(
        adapter.requests[5].path,
        '/WonderFlixWatchParty/Invites/Admin/Users/u1/Expiry',
      );
      expect(adapter.requests[5].data, {
        'ExpiresAt': '2027-01-01T12:00:00.000Z',
        'ReEnable': false,
      });

      expect(adapter.requests[6].method, 'PUT');
      expect(
        adapter.requests[6].path,
        '/WonderFlixWatchParty/Invites/Admin/Users/u1/Enabled',
      );
      expect(adapter.requests[6].data, {'Enabled': false});
    });

    test('le rotte admin preservano ApiException grezza (403, 409, 400)',
        () async {
      adapter.handler =
          (_) => const FakeResponse(403, {'Code': 'NotAllowed'});
      await expectLater(
        api.setUserEnabled('u1', enabled: false),
        throwsA(isA<ForbiddenException>()),
      );

      adapter.handler = (_) => const FakeResponse(409, {'Code': 'CodeTaken'});
      Object? caught;
      try {
        await api.createInvite(const CreateInviteInput(code: 'DUP'));
      } on Object catch (error) {
        caught = error;
      }
      expect(caught, isA<ServerErrorException>());
      expect((caught! as ServerErrorException).statusCode, 409);
      expect(pluginErrorCode(caught), 'CodeTaken');
    });
  });

  group('invite_labels', () {
    final it = lookupAppLocalizations(const Locale('it'));
    final en = lookupAppLocalizations(const Locale('en'));

    test('formatInviteDuration e formatInviteDurationMinutes', () {
      expect(formatInviteDuration(it, Duration.zero), '1 minuto');
      expect(formatInviteDuration(it, const Duration(minutes: -5)), '1 minuto');
      expect(formatInviteDuration(it, const Duration(minutes: 45)), '45 minuti');
      expect(formatInviteDuration(it, const Duration(minutes: 60)), '1 ora');
      expect(formatInviteDuration(it, const Duration(minutes: 90)), '2 ore');
      expect(
        formatInviteDuration(it, const Duration(hours: 23, minutes: 45)),
        '1 giorno',
      );
      expect(formatInviteDurationMinutes(en, 1), '1 minute');
      expect(formatInviteDurationMinutes(en, 120), '2 hours');
      expect(formatInviteDurationMinutes(en, 10080), '7 days');
    });

    test('formatTimeUntil clamp a 1 minuto per date passate o vicine', () {
      final now = DateTime.utc(2026, 12, 1, 12);
      expect(
        formatTimeUntil(it, now.subtract(const Duration(hours: 2)), now),
        '1 minuto',
      );
      expect(formatTimeUntil(it, now, now), '1 minuto');
      expect(
        formatTimeUntil(it, now.add(const Duration(seconds: 30)), now),
        '1 minuto',
      );
      expect(
        formatTimeUntil(it, now.add(const Duration(hours: 3)), now),
        '3 ore',
      );
      expect(
        formatTimeUntil(en, now.add(const Duration(days: 2)), now),
        '2 days',
      );
    });

    test('formatExpiryDate usa la locale', () {
      final local = DateTime(2026, 12, 5, 14, 30);
      expect(formatExpiryDate(local, locale: const Locale('it')),
          contains('2026'));
      expect(formatExpiryDate(local, locale: const Locale('it')),
          contains('14:30'));
      expect(formatExpiryDate(local, locale: const Locale('en')),
          contains('Dec'));
    });

    test('buildInviteUrl gestisce url configurato, web con subpath e desktop',
        () {
      expect(
        buildInviteUrl(
          code: 'ab/c 1',
          configuredPublicUrl: 'https://wf.example.com/wonderflix/?a=1#old',
          isWeb: false,
        ),
        'https://wf.example.com/wonderflix/#/invite/ab%2Fc%201',
      );
      expect(
        buildInviteUrl(
          code: 'VIP',
          configuredPublicUrl: 'https://wf.example.com///',
          isWeb: false,
        ),
        'https://wf.example.com/#/invite/VIP',
      );
      expect(
        buildInviteUrl(
          code: 'VIP',
          configuredPublicUrl: '   ',
          isWeb: true,
          baseUri: Uri.parse('https://wf.example.com/wonderflix/#/admin?tab=users'),
        ),
        'https://wf.example.com/wonderflix/#/invite/VIP',
      );
      expect(
        buildInviteUrl(
          code: 'VIP',
          configuredPublicUrl: '',
          isWeb: true,
          baseUri: Uri.parse('https://wf.example.com/'),
        ),
        'https://wf.example.com/#/invite/VIP',
      );
      expect(
        buildInviteUrl(
          code: 'VIP',
          configuredPublicUrl: '',
          isWeb: false,
        ),
        isNull,
      );
      expect(
        buildInviteUrl(
          code: 'VIP',
          configuredPublicUrl: 'not a valid url',
          isWeb: false,
        ),
        isNull,
      );
      expect(
        buildInviteUrl(
          code: 'VIP',
          configuredPublicUrl: 'javascript://example.com/%0aalert(1)',
          isWeb: false,
        ),
        isNull,
      );
      expect(
        buildInviteUrl(
          code: 'VIP',
          configuredPublicUrl: 'ftp://wf.example.com/wonderflix',
          isWeb: false,
        ),
        isNull,
      );
      expect(
        buildInviteUrl(
          code: 'VIP',
          configuredPublicUrl: 'https://user:pass@wf.example.com/wonderflix/',
          isWeb: false,
        ),
        'https://wf.example.com/wonderflix/#/invite/VIP',
      );
    });

    test('inviteFailureText copre ogni InviteFailure', () {
      for (final failure in InviteFailure.values) {
        expect(inviteFailureText(it, failure), isNotEmpty);
        expect(inviteFailureText(en, failure), isNotEmpty);
      }
      expect(inviteFailureText(it, InviteFailure.inviteExpired),
          it.inviteErrorExpired);
      expect(inviteFailureText(en, InviteFailure.weakPassword),
          en.accountPasswordTooShort);
      expect(inviteFailureText(it, InviteFailure.network),
          it.errorServerUnreachable);
    });

    test('inviteAdminErrorText mappa i codici admin e ripiega', () {
      expect(
        inviteAdminErrorText(
          it,
          const ServerErrorException(409, {'Code': 'CodeTaken'}),
        ),
        it.adminInviteErrorCodeTaken,
      );
      expect(
        inviteAdminErrorText(
          en,
          const ServerErrorException(400, {'Code': 'InvalidCode'}),
        ),
        en.adminInviteErrorCodeInvalid,
      );
      expect(
        inviteAdminErrorText(
          it,
          const ServerErrorException(400, {'Code': 'InvalidSettings'}),
        ),
        it.adminInviteErrorInvalidSettings,
      );
      expect(
        inviteAdminErrorText(
          it,
          const ServerErrorException(409, {'Code': 'TemplateMissing'}),
        ),
        it.inviteErrorTemplateMissing,
      );
      expect(
        inviteAdminErrorText(
          it,
          const ServerErrorException(400, {'Code': 'UnknownInvite'}),
        ),
        it.inviteErrorInvalid,
      );
      expect(
        inviteAdminErrorText(
          it,
          const ServerErrorException(400, {'Code': 'UnknownUser'}),
        ),
        it.adminUsersUnknown,
      );
      expect(
        inviteAdminErrorText(
          it,
          const ForbiddenException({'Code': 'NotAllowed'}),
        ),
        it.adminUsersErrorNotAllowed,
      );
      expect(
        inviteAdminErrorText(it, const ServerErrorException(502)),
        it.errorServerUnreachable,
      );
      expect(
        inviteAdminErrorText(
          it,
          const ServerErrorException(409, {'Code': 'NoContacts'}),
          userName: 'Alice',
        ),
        it.adminUsersNoContacts('Alice'),
      );
      expect(
        inviteAdminErrorText(it, StateError('boom')),
        it.errorGeneric,
      );
    });
  });
}
