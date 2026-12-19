import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/social/invite_models.dart';
import '../social/social_providers.dart';
import 'admin_tab_controller.dart';

/// Controller della scheda Inviti (admin): legge inviti e impostazioni
/// all'apertura, dopo ogni azione e ogni [every].
class InvitesAdminController extends AdminTabController<AdminInvitesOverview> {
  static const every = Duration(minutes: 2);

  @override
  Duration get interval => every;

  @override
  Future<AdminInvitesOverview> fetch() =>
      ref.read(inviteApiProvider).listInvites();

  Future<AdminInvite> createInvite(CreateInviteInput input) =>
      act(() => ref.read(inviteApiProvider).createInvite(input));

  Future<AdminInvite> updateInvite(String inviteId, UpdateInviteInput input) =>
      act(() => ref.read(inviteApiProvider).updateInvite(inviteId, input));

  Future<void> deleteInvite(String inviteId) =>
      act(() => ref.read(inviteApiProvider).deleteInvite(inviteId));

  /// Revoca o riattiva [invite] preservando tutti gli altri campi.
  Future<AdminInvite> setRevoked(AdminInvite invite, {required bool revoked}) =>
      updateInvite(
        invite.id,
        UpdateInviteInput(
          code: invite.code,
          label: invite.label,
          expiresAt: invite.expiresAt,
          maxUses: invite.maxUses,
          userDurationMinutes: invite.userDurationMinutes,
          templateUserId: invite.templateUserId,
          revoked: revoked,
        ),
      );

  Future<InviteSettings> updateSettings(UpdateInviteSettingsInput input) =>
      act(() => ref.read(inviteApiProvider).updateSettings(input));
}

final invitesAdminControllerProvider = NotifierProvider.autoDispose<
    InvitesAdminController,
    AdminData<AdminInvitesOverview>>(InvitesAdminController.new);
