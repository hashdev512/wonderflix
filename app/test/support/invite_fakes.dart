import 'dart:async';

import 'package:flutter_riverpod/misc.dart';
import 'package:wonderflix/core/jellyfin/api_exception.dart';
import 'package:wonderflix/core/social/invite_api.dart';
import 'package:wonderflix/core/social/invite_models.dart';
import 'package:wonderflix/features/social/social_providers.dart';

/// `InviteApi` finta per i test: registra le chiamate, aggiorna in memoria
/// [overviewValue] e lancia gli errori configurati.
class FakeInviteApi implements InviteApi {
  PublicInvite publicInviteResult = const PublicInvite(
    code: 'ABC123',
    channels: AccountChannels(discord: true, email: true),
    minPasswordLength: 6,
  );
  InviteFailure? publicInviteFailure;

  RedeemInviteResult redeemResult = const RedeemInviteResult(
    userId: 'u-new',
    username: 'alice',
  );
  InviteFailure? redeemFailure;

  AdminInvitesOverview overviewValue = const AdminInvitesOverview(
    invites: [],
    settings: InviteSettings(
      publicUrl: '',
      defaultTemplateMissing: false,
      expiryWarningHours: 24,
    ),
  );
  Object? listInvitesError;

  AdminInvite? createInviteResult;
  AdminInvite? updateInviteResult;
  Object? actionError;

  /// Se presente, tutte le mutazioni attendono il completamento prima di
  /// restituire il risultato o lanciare l'errore.
  Completer<void>? gate;

  final calls = <String>[];
  final redeemCalls = <({
    String code,
    String username,
    String password,
    String? email,
    String? discord,
    String language,
  })>[];
  final createCalls = <CreateInviteInput>[];
  final updateCalls = <(String, UpdateInviteInput)>[];
  final deleteCalls = <String>[];
  final settingsCalls = <UpdateInviteSettingsInput>[];
  final userExpiryCalls = <({
    String userId,
    DateTime? expiresAt,
    bool reEnable,
  })>[];
  final userEnabledCalls = <({String userId, bool enabled})>[];

  int _nextId = 1;

  Future<void> _waitAndThrow(Object? error) async {
    await gate?.future;
    if (error != null) throw error;
  }

  @override
  Future<PublicInvite> getPublicInvite(String code) async {
    calls.add('getPublic:$code');
    if (publicInviteFailure != null) {
      throw InviteException(publicInviteFailure!);
    }
    return publicInviteResult;
  }

  @override
  Future<RedeemInviteResult> redeemInvite(
    String code, {
    required String username,
    required String password,
    String? email,
    String? discord,
    required String language,
  }) async {
    calls.add('redeem:$code:$username');
    redeemCalls.add((
      code: code,
      username: username,
      password: password,
      email: email,
      discord: discord,
      language: language,
    ));
    await gate?.future;
    if (redeemFailure != null) throw InviteException(redeemFailure!);
    return redeemResult;
  }

  @override
  Future<AdminInvitesOverview> listInvites() async {
    calls.add('listInvites');
    final error = listInvitesError;
    if (error != null) throw error;
    return overviewValue;
  }

  @override
  Future<AdminInvite> createInvite(CreateInviteInput input) async {
    calls.add('createInvite:${input.code ?? 'auto'}');
    createCalls.add(input);
    await _waitAndThrow(actionError);
    final idNum = _nextId++;
    final created = createInviteResult ??
        AdminInvite(
          id: 'inv-$idNum',
          code: input.code ?? 'AUTO$idNum',
          label: input.label,
          createdAt: DateTime.utc(2026, 12, 1, 12),
          expiresAt: input.expiresAt?.toUtc(),
          maxUses: input.maxUses,
          uses: 0,
          userDurationMinutes: input.userDurationMinutes,
          templateUserId: input.templateUserId,
          templateMissing: false,
          revoked: false,
          status: InviteStatus.active,
        );
    overviewValue = AdminInvitesOverview(
      invites: [created, ...overviewValue.invites],
      settings: overviewValue.settings,
    );
    return created;
  }

  @override
  Future<AdminInvite> updateInvite(
    String inviteId,
    UpdateInviteInput input,
  ) async {
    calls.add('updateInvite:$inviteId');
    updateCalls.add((inviteId, input));
    await _waitAndThrow(actionError);
    final override = updateInviteResult;
    if (override != null) {
      overviewValue = AdminInvitesOverview(
        invites: [
          for (final inv in overviewValue.invites)
            if (inv.id == inviteId) override else inv,
        ],
        settings: overviewValue.settings,
      );
      return override;
    }
    AdminInvite? updated;
    final nextInvites = [
      for (final inv in overviewValue.invites)
        if (inv.id == inviteId)
          updated = AdminInvite(
            id: inv.id,
            code: input.code,
            label: input.label,
            createdAt: inv.createdAt,
            expiresAt: input.expiresAt?.toUtc(),
            maxUses: input.maxUses,
            uses: inv.uses,
            userDurationMinutes: input.userDurationMinutes,
            templateUserId: input.templateUserId,
            templateUserName: inv.templateUserName,
            templateMissing: inv.templateMissing,
            revoked: input.revoked,
            status: _statusFor(
              revoked: input.revoked,
              expiresAt: input.expiresAt?.toUtc(),
              maxUses: input.maxUses,
              uses: inv.uses,
            ),
            redeemedBy: inv.redeemedBy,
          )
        else
          inv,
    ];
    if (updated == null) {
      throw const ServerErrorException(400, {'Code': 'UnknownInvite'});
    }
    overviewValue = AdminInvitesOverview(
      invites: nextInvites,
      settings: overviewValue.settings,
    );
    return updated;
  }

  static InviteStatus _statusFor({
    required bool revoked,
    required DateTime? expiresAt,
    required int? maxUses,
    required int uses,
  }) {
    if (revoked) return InviteStatus.revoked;
    if (expiresAt != null && !expiresAt.isAfter(DateTime.now().toUtc())) {
      return InviteStatus.expired;
    }
    if (maxUses != null && uses >= maxUses) return InviteStatus.exhausted;
    return InviteStatus.active;
  }

  @override
  Future<void> deleteInvite(String inviteId) async {
    calls.add('deleteInvite:$inviteId');
    deleteCalls.add(inviteId);
    await _waitAndThrow(actionError);
    overviewValue = AdminInvitesOverview(
      invites: [
        for (final inv in overviewValue.invites)
          if (inv.id != inviteId) inv,
      ],
      settings: overviewValue.settings,
    );
  }

  @override
  Future<InviteSettings> updateSettings(
    UpdateInviteSettingsInput input,
  ) async {
    calls.add('updateSettings');
    settingsCalls.add(input);
    await _waitAndThrow(actionError);
    final updated = InviteSettings(
      publicUrl: input.publicUrl ?? '',
      defaultTemplateUserId: input.defaultTemplateUserId,
      defaultTemplateUserName: overviewValue.settings.defaultTemplateUserName,
      defaultTemplateMissing: false,
      expiryWarningHours: input.expiryWarningHours,
    );
    overviewValue = AdminInvitesOverview(
      invites: overviewValue.invites,
      settings: updated,
    );
    return updated;
  }

  @override
  Future<void> setUserExpiry(
    String userId, {
    DateTime? expiresAt,
    bool reEnable = true,
  }) async {
    calls.add('setUserExpiry:$userId');
    userExpiryCalls.add((
      userId: userId,
      expiresAt: expiresAt,
      reEnable: reEnable,
    ));
    await _waitAndThrow(actionError);
  }

  @override
  Future<void> setUserEnabled(String userId, {required bool enabled}) async {
    calls.add('setUserEnabled:$userId:$enabled');
    userEnabledCalls.add((userId: userId, enabled: enabled));
    await _waitAndThrow(actionError);
  }
}

/// Override per collegare [api] nei widget test.
List<Override> inviteTestOverrides(FakeInviteApi api) => [
      inviteApiProvider.overrideWithValue(api),
    ];
