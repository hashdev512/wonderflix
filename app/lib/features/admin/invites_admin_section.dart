import 'dart:async';

import 'package:clock/clock.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../app/theme.dart';
import '../../core/jellyfin/json_fields.dart';
import '../../core/social/invite_models.dart';
import '../../core/social/plugin_admin_models.dart';
import '../../l10n/gen/app_localizations.dart';
import '../../ui/form_factor.dart';
import '../../ui/states.dart';
import '../../ui/wf_menus.dart';
import '../invites/invite_labels.dart';
import 'admin_confirm_dialog.dart';
import 'admin_widgets.dart';
import 'invite_editor_dialog.dart';
import 'invite_redemptions_dialog.dart';
import 'invite_settings_dialog.dart';
import 'invites_admin_controller.dart';

/// Spazio fra le card degli inviti, in orizzontale e in verticale.
const _tileGap = 8.0;

/// Larghezza del posto del menu overflow su layout largo.
const _menuWidth = 40.0;

/// Lato dello spinner che sostituisce l'icona del menu mentre la card lavora.
const _spinnerSize = 16.0;

enum _InviteMenuAction { redemptions, toggleRevoked, delete }

/// Sezione Inviti dentro la scheda Utenti: barra azioni, avviso URL pubblico
/// su desktop senza URL configurato ed elenco responsive di card invito.
class InvitesAdminSection extends ConsumerWidget {
  const InvitesAdminSection({super.key, required this.users});

  final List<AdminAccountUser> users;

  Future<void> _createInvite(BuildContext context, AppLocalizations l) async {
    final messenger = ScaffoldMessenger.of(context);
    final created = await showInviteEditorDialog(context, users: users);
    if (created != null && context.mounted) {
      messenger.showSnackBar(SnackBar(content: Text(l.adminInvitesCreated)));
    }
  }

  Future<void> _openSettings(
    BuildContext context,
    AppLocalizations l,
    InviteSettings settings,
  ) async {
    final messenger = ScaffoldMessenger.of(context);
    final saved = await showInviteSettingsDialog(
      context,
      settings: settings,
      users: users,
    );
    if (saved != null && context.mounted) {
      messenger
          .showSnackBar(SnackBar(content: Text(l.adminInviteSettingsSaved)));
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = AppLocalizations.of(context);
    final data = ref.watch(invitesAdminControllerProvider);
    final overview = data.value;
    if (overview == null) {
      final error = data.error;
      if (error == null) {
        return const Padding(
          padding: EdgeInsets.symmetric(vertical: 48),
          child: LoadingView(),
        );
      }
      return ErrorView(
        error: error,
        onRetry: () => unawaited(
          ref.read(invitesAdminControllerProvider.notifier).refresh(),
        ),
      );
    }

    final invites = overview.invites;
    final settings = overview.settings;
    final updatedAt = data.updatedAt;
    final perRow = FormFactor.of(context).compact ? 1 : 2;
    final missingPublicUrl = !kIsWeb && settings.publicUrl.trim().isEmpty;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (data.stale && updatedAt != null) ...[
          AdminStaleNote(updatedAt: updatedAt),
          const SizedBox(height: 12),
        ],
        Wrap(
          spacing: 8,
          runSpacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            FilledButton.icon(
              key: const Key('invites-new'),
              style: FilledButton.styleFrom(minimumSize: const Size(0, 40)),
              onPressed: () => unawaited(_createInvite(context, l)),
              icon: const Icon(LucideIcons.plus, size: 16),
              label: Text(l.adminInvitesNew),
            ),
            OutlinedButton.icon(
              key: const Key('invites-settings'),
              style: OutlinedButton.styleFrom(
                minimumSize: const Size(0, 40),
                foregroundColor: WfColors.cream,
                side: const BorderSide(color: WfColors.border),
              ),
              onPressed: () => unawaited(_openSettings(context, l, settings)),
              icon: const Icon(LucideIcons.settings2, size: 16),
              label: Text(l.adminInvitesSettings),
            ),
          ],
        ),
        if (missingPublicUrl) ...[
          const SizedBox(height: 12),
          _MissingPublicUrlBanner(
            message: l.adminInvitesMissingPublicUrl,
            actionLabel: l.adminInvitesSettings,
            onOpenSettings: () =>
                unawaited(_openSettings(context, l, settings)),
          ),
        ],
        const SizedBox(height: 14),
        if (invites.isEmpty)
          AdminEmptyText(text: l.adminInvitesEmpty)
        else
          for (var i = 0; i < invites.length; i += perRow)
            Padding(
              padding: const EdgeInsets.only(bottom: _tileGap),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  for (var j = i; j < i + perRow; j++) ...[
                    if (j > i) const SizedBox(width: _tileGap),
                    Expanded(
                      child: j < invites.length
                          ? _InviteCard(
                              key: Key('invite-card-${invites[j].id}'),
                              invite: invites[j],
                              publicUrl: settings.publicUrl,
                              users: users,
                            )
                          : const SizedBox.shrink(),
                    ),
                  ],
                ],
              ),
            ),
      ],
    );
  }
}

class _MissingPublicUrlBanner extends StatelessWidget {
  const _MissingPublicUrlBanner({
    required this.message,
    required this.actionLabel,
    required this.onOpenSettings,
  });

  final String message;
  final String actionLabel;
  final VoidCallback onOpenSettings;

  @override
  Widget build(BuildContext context) => Container(
        key: const Key('invites-missing-public-url'),
        padding: const EdgeInsets.fromLTRB(12, 10, 12, 6),
        decoration: BoxDecoration(
          color: WfColors.gold.withValues(alpha: 0.1),
          border: Border.all(color: WfColors.gold.withValues(alpha: 0.35)),
          borderRadius: BorderRadius.circular(6),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Padding(
              padding: EdgeInsets.only(top: 2),
              child: Icon(
                LucideIcons.triangleAlert,
                size: 16,
                color: WfColors.gold,
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    message,
                    style: const TextStyle(color: WfColors.gold, fontSize: 13),
                  ),
                  TextButton(
                    key: const Key('invites-missing-url-settings'),
                    style: TextButton.styleFrom(
                      padding: EdgeInsets.zero,
                      minimumSize: const Size(0, 36),
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    ),
                    onPressed: onOpenSettings,
                    child: Text(actionLabel),
                  ),
                ],
              ),
            ),
          ],
        ),
      );
}

class _InviteCard extends ConsumerStatefulWidget {
  const _InviteCard({
    super.key,
    required this.invite,
    required this.publicUrl,
    required this.users,
  });

  final AdminInvite invite;
  final String publicUrl;
  final List<AdminAccountUser> users;

  @override
  ConsumerState<_InviteCard> createState() => _InviteCardState();
}

class _InviteCardState extends ConsumerState<_InviteCard>
    with AutomaticKeepAliveClientMixin {
  bool _busy = false;

  @override
  bool get wantKeepAlive => _busy;

  AdminInvite get _invite => widget.invite;

  Future<void> _run(Future<void> Function() action) async {
    if (_busy) return;
    setState(() => _busy = true);
    updateKeepAlive();
    try {
      await action();
    } finally {
      if (mounted) {
        setState(() => _busy = false);
        updateKeepAlive();
      }
    }
  }

  Future<void> _copy(AppLocalizations l, String? url) async {
    final messenger = ScaffoldMessenger.of(context);
    await Clipboard.setData(ClipboardData(text: url ?? _invite.code));
    if (mounted) {
      messenger.showSnackBar(
        SnackBar(
          content: Text(
            url != null ? l.adminInvitesLinkCopied : l.adminInvitesCodeCopied,
          ),
        ),
      );
    }
  }

  Future<void> _edit() async {
    final l = AppLocalizations.of(context);
    final messenger = ScaffoldMessenger.of(context);
    final updated = await showInviteEditorDialog(
      context,
      existing: _invite,
      users: widget.users,
    );
    if (updated != null && mounted) {
      messenger.showSnackBar(SnackBar(content: Text(l.adminInvitesUpdated)));
    }
  }

  Future<void> _toggleRevoked() async {
    final l = AppLocalizations.of(context);
    final messenger = ScaffoldMessenger.of(context);
    String text;
    try {
      await ref
          .read(invitesAdminControllerProvider.notifier)
          .setRevoked(_invite, revoked: !_invite.revoked);
      text = l.adminInvitesUpdated;
    } on Object catch (error) {
      text = inviteAdminErrorText(l, error);
    }
    if (mounted) messenger.showSnackBar(SnackBar(content: Text(text)));
  }

  Future<void> _delete() async {
    final l = AppLocalizations.of(context);
    final messenger = ScaffoldMessenger.of(context);
    final confirmed = await showAdminConfirmDialog(
      context,
      title: l.adminInvitesDelete,
      message: l.adminInvitesDeleteConfirm(_invite.code),
      confirmLabel: l.adminInvitesDelete,
    );
    if (!confirmed || !mounted) return;
    String text;
    try {
      await ref
          .read(invitesAdminControllerProvider.notifier)
          .deleteInvite(_invite.id);
      text = l.adminInvitesDeleted;
    } on Object catch (error) {
      text = inviteAdminErrorText(l, error);
    }
    if (mounted) messenger.showSnackBar(SnackBar(content: Text(text)));
  }

  void _selectMenu(_InviteMenuAction action) {
    switch (action) {
      case _InviteMenuAction.redemptions:
        unawaited(showInviteRedemptionsDialog(context, invite: _invite));
      case _InviteMenuAction.toggleRevoked:
        unawaited(_run(_toggleRevoked));
      case _InviteMenuAction.delete:
        unawaited(_run(_delete));
    }
  }

  String _expiryText(AppLocalizations l, DateTime now, Locale locale) {
    final expiresAt = _invite.expiresAt;
    if (expiresAt == null) return l.adminInvitesLinkNeverExpires;
    if (!expiresAt.isAfter(now)) {
      return formatExpiryDate(expiresAt, locale: locale);
    }
    return l.adminInvitesLinkExpires(formatTimeUntil(l, expiresAt, now));
  }

  String _templateText(AppLocalizations l) {
    final id = _invite.templateUserId;
    if (id == null || id.isEmpty) {
      return l.adminInvitesTemplateLabel(l.adminInvitesTemplateDefault);
    }
    final name = _invite.templateUserName?.trim();
    if (name != null && name.isNotEmpty) {
      return l.adminInvitesTemplateLabel(name);
    }
    if (_invite.templateMissing) {
      return l.adminInvitesTemplateLabel(l.adminInvitesTemplateMissingOption);
    }
    final key = jellyfinIdKey(id);
    for (final user in widget.users) {
      if (jellyfinIdKey(user.id) == key) {
        return l.adminInvitesTemplateLabel(user.name);
      }
    }
    return l.adminInvitesTemplateLabel(l.adminInvitesTemplateMissingOption);
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final l = AppLocalizations.of(context);
    final locale = Localizations.localeOf(context);
    final now = clock.now();
    final invite = _invite;
    final url = buildInviteUrl(
      code: invite.code,
      configuredPublicUrl: widget.publicUrl,
    );
    final label = invite.label?.trim();
    final usesText = invite.maxUses == null
        ? l.adminInvitesUsesUnlimited(invite.uses)
        : l.adminInvitesUsesCount(invite.uses, invite.maxUses!);
    final durationText = invite.userDurationMinutes == null
        ? l.adminInvitesAccountPermanent
        : l.adminInvitesAccountDuration(
            formatInviteDurationMinutes(l, invite.userDurationMinutes!),
          );
    final (statusLabel, statusColor, statusBg) = switch (invite.status) {
      InviteStatus.active => (
          l.adminInvitesStatusActive,
          WfColors.online,
          WfColors.online.withValues(alpha: 0.14),
        ),
      InviteStatus.expired => (
          l.adminInvitesStatusExpired,
          WfColors.gold,
          WfColors.gold.withValues(alpha: 0.18),
        ),
      InviteStatus.exhausted => (
          l.adminInvitesStatusExhausted,
          WfColors.creamMuted,
          WfColors.cream.withValues(alpha: 0.08),
        ),
      InviteStatus.revoked => (
          l.adminInvitesStatusRevoked,
          WfColors.error,
          WfColors.error.withValues(alpha: 0.16),
        ),
    };

    const metaStyle = TextStyle(color: WfColors.creamMuted, fontSize: 12.5);

    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: WfColors.surface,
        border: Border.all(color: WfColors.border),
        borderRadius: BorderRadius.circular(6),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            spacing: 8,
            runSpacing: 4,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text(
                invite.code,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontFamily: 'monospace',
                  fontWeight: FontWeight.w600,
                  fontSize: 14,
                  color: WfColors.cream,
                ),
              ),
              _InvitePill(
                text: statusLabel,
                color: statusColor,
                background: statusBg,
              ),
              if (invite.templateMissing)
                _InvitePill(
                  text: l.adminInvitesTemplateMissingBadge,
                  color: WfColors.gold,
                  background: WfColors.gold.withValues(alpha: 0.18),
                  icon: LucideIcons.triangleAlert,
                ),
            ],
          ),
          if (label != null && label.isNotEmpty) ...[
            const SizedBox(height: 2),
            Text(
              label,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(color: WfColors.creamMuted, fontSize: 12.5),
            ),
          ],
          const SizedBox(height: 8),
          Text(usesText, style: metaStyle),
          const SizedBox(height: 2),
          Text(_expiryText(l, now, locale), style: metaStyle),
          const SizedBox(height: 2),
          Text(durationText, style: metaStyle),
          const SizedBox(height: 2),
          Text(
            _templateText(l),
            overflow: TextOverflow.ellipsis,
            style: metaStyle,
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: Wrap(
                  spacing: 8,
                  runSpacing: 4,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    OutlinedButton.icon(
                      key: Key('invite-copy-${invite.id}'),
                      style: OutlinedButton.styleFrom(
                        minimumSize: const Size(0, 36),
                        padding: const EdgeInsets.symmetric(horizontal: 10),
                        foregroundColor: WfColors.cream,
                        side: const BorderSide(color: WfColors.border),
                      ),
                      onPressed: () => unawaited(_copy(l, url)),
                      icon: Icon(
                        url != null ? LucideIcons.link : LucideIcons.copy,
                        size: 14,
                      ),
                      label: Text(
                        url != null
                            ? l.adminInvitesCopyLink
                            : l.adminInvitesCopyCode,
                      ),
                    ),
                    TextButton.icon(
                      key: Key('invite-edit-${invite.id}'),
                      style: TextButton.styleFrom(
                        minimumSize: const Size(0, 36),
                        padding: const EdgeInsets.symmetric(horizontal: 10),
                      ),
                      onPressed: _busy ? null : () => unawaited(_edit()),
                      icon: const Icon(LucideIcons.pencil, size: 14),
                      label: Text(l.adminInvitesEdit),
                    ),
                  ],
                ),
              ),
              SizedBox(
                width: FormFactor.of(context).compact
                    ? minTouchTarget
                    : _menuWidth,
                child: PopupMenuButton<_InviteMenuAction>(
                  useRootNavigator: true,
                  key: Key('invite-menu-${invite.id}'),
                  enabled: !_busy,
                  icon: _busy
                      ? const SizedBox.square(
                          dimension: _spinnerSize,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(
                          LucideIcons.ellipsisVertical,
                          size: 18,
                          color: WfColors.creamMuted,
                        ),
                  popUpAnimationStyle: wfPopUpAnimation(context),
                  onSelected: _selectMenu,
                  itemBuilder: (_) => [
                    PopupMenuItem(
                      value: _InviteMenuAction.redemptions,
                      child: Text(l.adminInvitesRedemptions),
                    ),
                    PopupMenuItem(
                      value: _InviteMenuAction.toggleRevoked,
                      child: Text(
                        invite.revoked
                            ? l.adminInvitesReactivate
                            : l.adminInvitesRevoke,
                      ),
                    ),
                    PopupMenuItem(
                      value: _InviteMenuAction.delete,
                      child: Text(l.adminInvitesDelete),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _InvitePill extends StatelessWidget {
  const _InvitePill({
    required this.text,
    required this.color,
    required this.background,
    this.icon,
  });

  final String text;
  final Color color;
  final Color background;
  final IconData? icon;

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
        decoration: BoxDecoration(
          color: background,
          borderRadius: BorderRadius.circular(4),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (icon != null) ...[
              Icon(icon, size: 12, color: color),
              const SizedBox(width: 4),
            ],
            Text(text, style: TextStyle(color: color, fontSize: 12)),
          ],
        ),
      );
}
