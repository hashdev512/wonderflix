import 'dart:async';

import 'package:clock/clock.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../app/theme.dart';
import '../../core/social/plugin_admin_models.dart';
import '../../l10n/gen/app_localizations.dart';
import '../../ui/wf_dialog.dart';
import '../auth/password_login_form.dart';
import '../invites/invite_labels.dart';
import 'account_admin_controllers.dart';

/// Esito del dialogo di scadenza account.
enum UserExpiryDialogOutcome { saved, cleared }

/// Preset rapidi in giorni per impostare una nuova scadenza a partire da ora.
const _expiryPresetDays = [7, 30, 90];

/// Apre il dialogo per impostare o rimuovere la scadenza di [user].
Future<UserExpiryDialogOutcome?> showUserExpiryDialog(
  BuildContext context, {
  required AdminAccountUser user,
}) {
  final l = AppLocalizations.of(context);
  final title = l.adminUsersExpiryDialogTitle(user.name);
  return showWfDialog<UserExpiryDialogOutcome>(
    context,
    semanticLabel: title,
    compactTitle: title,
    builder: (_) => UserExpiryDialog(user: user),
  );
}

/// Dialogo admin per modificare la scadenza dell'account di [user] (preset
/// rapidi, permanente o data/ora personalizzata) con opzione di riattivazione
/// per gli utenti disattivati.
class UserExpiryDialog extends ConsumerStatefulWidget {
  const UserExpiryDialog({super.key, required this.user});

  final AdminAccountUser user;

  @override
  ConsumerState<UserExpiryDialog> createState() => _UserExpiryDialogState();
}

class _UserExpiryDialogState extends ConsumerState<UserExpiryDialog> {
  late DateTime? _selectedExpiry = widget.user.expiresAt?.toUtc();
  int? _selectedPresetDays;
  bool _reEnable = true;
  bool _busy = false;
  String? _error;

  void _selectPermanent() {
    if (_busy) return;
    setState(() {
      _selectedExpiry = null;
      _selectedPresetDays = null;
      _error = null;
    });
  }

  void _selectPreset(int days) {
    if (_busy) return;
    setState(() {
      _selectedExpiry = clock.now().toUtc().add(Duration(days: days));
      _selectedPresetDays = days;
      _error = null;
    });
  }

  Future<void> _pickDateTime() async {
    if (_busy) return;
    final now = clock.now();
    final nowLocal = now.toLocal();
    final selected = _selectedExpiry;
    final baseLocal = (selected != null && selected.isAfter(now))
        ? selected.toLocal()
        : nowLocal.add(const Duration(days: 7));
    final firstDate = DateTime(nowLocal.year, nowLocal.month, nowLocal.day);
    final lastDate = DateTime(nowLocal.year + 20, nowLocal.month, nowLocal.day);
    final candidate = DateTime(baseLocal.year, baseLocal.month, baseLocal.day);
    final initialDate = candidate.isBefore(firstDate)
        ? firstDate
        : candidate.isAfter(lastDate)
            ? lastDate
            : candidate;

    final pickedDate = await showDatePicker(
      context: context,
      initialDate: initialDate,
      firstDate: firstDate,
      lastDate: lastDate,
    );
    if (pickedDate == null || !mounted) return;

    final pickedTime = await showTimePicker(
      context: context,
      initialTime: TimeOfDay.fromDateTime(baseLocal),
    );
    if (pickedTime == null || !mounted) return;

    final combined = DateTime(
      pickedDate.year,
      pickedDate.month,
      pickedDate.day,
      pickedTime.hour,
      pickedTime.minute,
    ).toUtc();
    setState(() {
      _selectedExpiry = combined;
      _selectedPresetDays = null;
      _error = null;
    });
  }

  Future<void> _submit() async {
    if (_busy) return;
    final l = AppLocalizations.of(context);
    final selected = _selectedExpiry;
    if (selected != null && !selected.isAfter(clock.now())) {
      setState(() => _error = l.adminInviteErrorInvalidSettings);
      return;
    }

    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await ref.read(accountUsersControllerProvider.notifier).setUserExpiry(
            widget.user.id,
            expiresAt: selected?.toUtc(),
            reEnable: _reEnable,
          );
      if (mounted) {
        Navigator.of(context).pop(
          selected == null
              ? UserExpiryDialogOutcome.cleared
              : UserExpiryDialogOutcome.saved,
        );
      }
    } on Object catch (error) {
      if (mounted) {
        setState(
          () => _error = inviteAdminErrorText(
            l,
            error,
            userName: widget.user.name,
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  String _formatExpiryStatus(
    AppLocalizations l,
    DateTime? expiry,
    DateTime now,
    Locale locale,
  ) {
    if (expiry == null) return l.adminUsersExpiryPermanent;
    final dateText = formatExpiryDate(expiry, locale: locale);
    if (!expiry.isAfter(now)) {
      return '${l.adminUsersExpiredBadge} · $dateText';
    }
    return '${l.adminUsersExpiresIn(formatTimeUntil(l, expiry, now))} · '
        '$dateText';
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final locale = Localizations.localeOf(context);
    final now = clock.now();
    final selected = _selectedExpiry;
    final currentStatus = _formatExpiryStatus(
      l,
      widget.user.expiresAt,
      now,
      locale,
    );
    final selectedStatus = _formatExpiryStatus(l, selected, now, locale);
    final selectedIsPast = selected != null && !selected.isAfter(now);
    final showReEnable =
        !widget.user.enabled && selected != null && selected.isAfter(now);

    final content = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (!wfDialogHasTitleBar(context)) ...[
          Text(
            l.adminUsersExpiryDialogTitle(widget.user.name),
            style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w600),
          ),
          const SizedBox(height: 8),
        ],
        Text(
          currentStatus,
          style: TextStyle(
            color: widget.user.expiresAt != null &&
                    !widget.user.expiresAt!.isAfter(now)
                ? WfColors.error
                : WfColors.creamMuted,
            fontSize: 13.5,
          ),
        ),
        const SizedBox(height: 16),
        if (_error != null) ...[
          ErrorBanner(_error!),
          const SizedBox(height: 12),
        ],
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final days in _expiryPresetDays)
              ChoiceChip(
                key: Key('user-expiry-preset-$days'),
                label: Text('+${l.adminUsersExpiryPresetDays(days)}'),
                selected: _selectedPresetDays == days,
                onSelected: _busy ? null : (_) => _selectPreset(days),
              ),
            ChoiceChip(
              key: const Key('user-expiry-permanent'),
              label: Text(l.adminUsersExpiryPermanent),
              selected: selected == null,
              onSelected: _busy ? null : (_) => _selectPermanent(),
            ),
          ],
        ),
        const SizedBox(height: 12),
        Align(
          alignment: Alignment.centerLeft,
          child: OutlinedButton.icon(
            key: const Key('user-expiry-pick-date'),
            style: OutlinedButton.styleFrom(
              minimumSize: const Size(0, 40),
              foregroundColor: WfColors.cream,
              side: const BorderSide(color: WfColors.border),
            ),
            onPressed: _busy ? null : () => unawaited(_pickDateTime()),
            icon: const Icon(LucideIcons.calendarClock, size: 18),
            label: Text(l.adminUsersExpiryPickDate),
          ),
        ),
        const SizedBox(height: 12),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          decoration: BoxDecoration(
            color: WfColors.surfaceHigh,
            borderRadius: BorderRadius.circular(6),
            border: Border.all(
              color: selectedIsPast
                  ? WfColors.error.withValues(alpha: 0.5)
                  : WfColors.border,
            ),
          ),
          child: Row(
            children: [
              Icon(
                selected == null ? LucideIcons.infinity : LucideIcons.clock,
                size: 16,
                color: selectedIsPast ? WfColors.error : WfColors.gold,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  selectedStatus,
                  style: TextStyle(
                    color: selectedIsPast ? WfColors.error : WfColors.cream,
                    fontSize: 13,
                  ),
                ),
              ),
            ],
          ),
        ),
        if (showReEnable) ...[
          const SizedBox(height: 8),
          CheckboxListTile(
            key: const Key('user-expiry-reenable'),
            value: _reEnable,
            contentPadding: EdgeInsets.zero,
            controlAffinity: ListTileControlAffinity.leading,
            title: Text(l.adminUsersExpiryReEnableCheck),
            onChanged: _busy
                ? null
                : (value) => setState(() => _reEnable = value ?? true),
          ),
        ],
        const SizedBox(height: 24),
        Row(
          mainAxisAlignment: MainAxisAlignment.end,
          children: [
            TextButton(
              key: const Key('user-expiry-cancel'),
              onPressed: _busy ? null : () => Navigator.of(context).pop(),
              child: Text(l.accountCancel),
            ),
            const SizedBox(width: 12),
            Flexible(
              child: FilledButton(
                key: const Key('user-expiry-submit'),
                style: FilledButton.styleFrom(minimumSize: const Size(0, 44)),
                onPressed: _busy ? null : () => unawaited(_submit()),
                child: Text(l.adminInviteSave),
              ),
            ),
          ],
        ),
      ],
    );

    return PopScope(
      canPop: !_busy,
      child: SingleChildScrollView(child: content),
    );
  }
}
