import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../app/theme.dart';
import '../../core/jellyfin/json_fields.dart';
import '../../core/social/invite_models.dart';
import '../../core/social/plugin_admin_api.dart';
import '../../core/social/plugin_admin_models.dart';
import '../../l10n/gen/app_localizations.dart';
import '../../ui/wf_dialog.dart';
import '../auth/password_login_form.dart';
import '../invites/invite_labels.dart';
import 'invites_admin_controller.dart';

const _warningHoursMin = 0;
const _warningHoursMax = 168;

/// Apre la finestra delle impostazioni globali degli inviti.
/// Restituisce le impostazioni salvate, oppure `null` se annullato.
Future<InviteSettings?> showInviteSettingsDialog(
  BuildContext context, {
  required InviteSettings settings,
  required List<AdminAccountUser> users,
}) {
  final l = AppLocalizations.of(context);
  return showWfDialog<InviteSettings>(
    context,
    semanticLabel: l.adminInviteSettingsTitle,
    compactTitle: l.adminInviteSettingsTitle,
    builder: (_) => InviteSettingsDialog(settings: settings, users: users),
  );
}

/// Form delle impostazioni globali degli inviti dentro [showWfDialog].
class InviteSettingsDialog extends ConsumerStatefulWidget {
  const InviteSettingsDialog({
    super.key,
    required this.settings,
    required this.users,
  });

  final InviteSettings settings;
  final List<AdminAccountUser> users;

  @override
  ConsumerState<InviteSettingsDialog> createState() =>
      _InviteSettingsDialogState();
}

class _InviteSettingsDialogState extends ConsumerState<InviteSettingsDialog> {
  late final TextEditingController _publicUrl;
  late final TextEditingController _warningHours;
  late String? _templateUserId;
  late bool _hasMissingTemplate;

  bool _busy = false;
  String? _warningHoursError;
  String? _error;

  @override
  void initState() {
    super.initState();
    _publicUrl = TextEditingController(text: widget.settings.publicUrl);
    _warningHours = TextEditingController(
      text: '${widget.settings.expiryWarningHours}',
    );
    final resolved = _resolveTemplateValue(
      widget.settings.defaultTemplateUserId,
      widget.users,
    );
    _templateUserId = resolved.value;
    _hasMissingTemplate = resolved.missing;
  }

  @override
  void dispose() {
    _publicUrl.dispose();
    _warningHours.dispose();
    super.dispose();
  }

  static ({String? value, bool missing}) _resolveTemplateValue(
    String? rawId,
    List<AdminAccountUser> users,
  ) {
    if (rawId == null || rawId.isEmpty) {
      return (value: null, missing: false);
    }
    final key = jellyfinIdKey(rawId);
    for (final user in users) {
      if (jellyfinIdKey(user.id) == key) {
        return (value: user.id, missing: false);
      }
    }
    return (value: rawId, missing: true);
  }

  Future<void> _submit() async {
    if (_busy) return;
    final l = AppLocalizations.of(context);
    final parsedHours = int.tryParse(_warningHours.text.trim());
    final hoursError = parsedHours == null ||
            parsedHours < _warningHoursMin ||
            parsedHours > _warningHoursMax
        ? l.adminInviteErrorInvalidSettings
        : null;
    setState(() {
      _error = null;
      _warningHoursError = hoursError;
    });
    if (hoursError != null) return;

    final rawUrl = _publicUrl.text.trim();
    setState(() => _busy = true);
    try {
      final saved = await ref
          .read(invitesAdminControllerProvider.notifier)
          .updateSettings(
            UpdateInviteSettingsInput(
              publicUrl: rawUrl.isEmpty ? null : rawUrl,
              defaultTemplateUserId: _templateUserId,
              expiryWarningHours: parsedHours!,
            ),
          );
      if (mounted) Navigator.of(context).pop(saved);
    } on Object catch (error) {
      if (!mounted) return;
      setState(() {
        _error = pluginErrorCode(error) == 'InvalidSettings'
            ? l.adminInviteErrorInvalidSettings
            : inviteAdminErrorText(l, error);
      });
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final missingId =
        _hasMissingTemplate ? widget.settings.defaultTemplateUserId : null;

    return PopScope(
      canPop: !_busy,
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (!wfDialogHasTitleBar(context)) ...[
              Text(
                l.adminInviteSettingsTitle,
                style: const TextStyle(
                  fontSize: 20,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 16),
            ],
            if (_error != null) ...[
              ErrorBanner(_error!),
              const SizedBox(height: 12),
            ],
            TextField(
              key: const Key('invite-settings-public-url'),
              controller: _publicUrl,
              enabled: !_busy,
              autocorrect: false,
              enableSuggestions: false,
              keyboardType: TextInputType.url,
              decoration: InputDecoration(
                labelText: l.adminInviteSettingsPublicUrl,
                helperText: l.adminInviteSettingsPublicUrlHelper,
                helperMaxLines: 2,
              ),
            ),
            const SizedBox(height: 14),
            DropdownButtonFormField<String?>(
              key: const Key('invite-settings-template'),
              initialValue: _templateUserId,
              isExpanded: true,
              dropdownColor: WfColors.surfaceHigh,
              decoration: InputDecoration(
                labelText: l.adminInviteSettingsDefaultTemplate,
              ),
              onChanged: _busy
                  ? null
                  : (value) => setState(() => _templateUserId = value),
              items: [
                DropdownMenuItem<String?>(
                  value: null,
                  child: Text(l.adminInvitesTemplateDefault),
                ),
                if (missingId != null)
                  DropdownMenuItem<String?>(
                    value: missingId,
                    child: Row(
                      children: [
                        const Icon(
                          LucideIcons.triangleAlert,
                          size: 16,
                          color: WfColors.gold,
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            widget.settings.defaultTemplateUserName ??
                                l.adminInvitesTemplateMissingOption,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(color: WfColors.gold),
                          ),
                        ),
                      ],
                    ),
                  ),
                for (final user in widget.users)
                  DropdownMenuItem<String?>(
                    value: user.id,
                    child: Text(
                      _templateUserLabel(l, user),
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 14),
            TextField(
              key: const Key('invite-settings-warning-hours'),
              controller: _warningHours,
              enabled: !_busy,
              keyboardType: TextInputType.number,
              inputFormatters: [FilteringTextInputFormatter.digitsOnly],
              onChanged: (_) {
                if (_warningHoursError != null) {
                  setState(() => _warningHoursError = null);
                }
              },
              onSubmitted: (_) => unawaited(_submit()),
              decoration: InputDecoration(
                labelText: l.adminInviteSettingsWarningHours,
                helperText: l.adminInviteSettingsWarningHoursHelper,
                helperMaxLines: 2,
                errorText: _warningHoursError,
                errorMaxLines: 2,
              ),
            ),
            const SizedBox(height: 24),
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                TextButton(
                  onPressed: _busy ? null : () => Navigator.of(context).pop(),
                  child: Text(l.accountCancel),
                ),
                const SizedBox(width: 12),
                Flexible(
                  child: FilledButton(
                    key: const Key('invite-settings-submit'),
                    style: FilledButton.styleFrom(minimumSize: const Size(0, 44)),
                    onPressed: _busy ? null : () => unawaited(_submit()),
                    child: Text(l.adminInviteSave),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  static String _templateUserLabel(AppLocalizations l, AdminAccountUser user) {
    final badges = <String>[
      if (user.isAdmin) l.adminUsersAdmin,
      if (!user.enabled) l.adminUsersDisabled,
    ];
    if (badges.isEmpty) return user.name;
    return '${user.name} (${badges.join(', ')})';
  }
}
