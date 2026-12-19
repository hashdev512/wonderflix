import 'dart:async';
import 'dart:math';

import 'package:clock/clock.dart';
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

const _slugAlphabet = 'abcdefghjkmnpqrstuvwxyz23456789';
const _slugLength = 12;
const _labelMaxLength = 100;
const _maxUsesMin = 1;
const _maxUsesMax = 10000;
const _durationMinutesMin = 5;
const _durationMinutesMax = 5256000;

enum _LinkExpiryPreset { h1, h24, d7, d30, never, custom }

enum _DurationUnit {
  minutes(1),
  hours(60),
  days(1440);

  const _DurationUnit(this.factor);

  final int factor;
}

/// Apre la finestra di creazione o modifica di un invito.
/// Restituisce l'invito salvato, oppure `null` se annullato.
Future<AdminInvite?> showInviteEditorDialog(
  BuildContext context, {
  AdminInvite? existing,
  required List<AdminAccountUser> users,
}) {
  final l = AppLocalizations.of(context);
  final title = existing == null
      ? l.adminInviteEditorCreateTitle
      : l.adminInviteEditorEditTitle;
  return showWfDialog<AdminInvite>(
    context,
    maxWidth: 540,
    semanticLabel: title,
    compactTitle: title,
    builder: (_) => InviteEditorDialog(existing: existing, users: users),
  );
}

/// Form di creazione/modifica di un invito dentro [showWfDialog].
class InviteEditorDialog extends ConsumerStatefulWidget {
  const InviteEditorDialog({
    super.key,
    this.existing,
    required this.users,
  });

  final AdminInvite? existing;
  final List<AdminAccountUser> users;

  @override
  ConsumerState<InviteEditorDialog> createState() => _InviteEditorDialogState();
}

class _InviteEditorDialogState extends ConsumerState<InviteEditorDialog> {
  final _random = Random.secure();
  late final TextEditingController _code;
  late final TextEditingController _label;
  late final TextEditingController _maxUses;
  late final TextEditingController _durationValue;

  late _LinkExpiryPreset _expiryPreset;
  DateTime? _expiresAt;
  late bool _unlimitedUses;
  late bool _accountExpires;
  late _DurationUnit _durationUnit;
  late String? _templateUserId;
  late bool _hasMissingTemplate;
  late bool _revoked;

  bool _busy = false;
  String? _codeError;
  String? _maxUsesError;
  String? _durationError;
  String? _error;

  bool get _isEdit => widget.existing != null;

  @override
  void initState() {
    super.initState();
    final existing = widget.existing;
    _code = TextEditingController(text: existing?.code ?? '');
    _label = TextEditingController(text: existing?.label ?? '');

    if (existing?.expiresAt != null) {
      _expiryPreset = _LinkExpiryPreset.custom;
      _expiresAt = existing!.expiresAt!.toUtc();
    } else {
      _expiryPreset = _LinkExpiryPreset.never;
      _expiresAt = null;
    }

    if (existing != null && existing.maxUses == null) {
      _unlimitedUses = true;
      _maxUses = TextEditingController(text: '1');
    } else {
      _unlimitedUses = false;
      _maxUses = TextEditingController(text: '${existing?.maxUses ?? 1}');
    }

    final duration = existing?.userDurationMinutes;
    if (duration != null) {
      _accountExpires = true;
      final (unit, value) = _decomposeDurationMinutes(duration);
      _durationUnit = unit;
      _durationValue = TextEditingController(text: '$value');
    } else {
      _accountExpires = false;
      _durationUnit = _DurationUnit.days;
      _durationValue = TextEditingController(text: '7');
    }

    final resolvedTemplate = _resolveTemplateValue(
      existing?.templateUserId,
      widget.users,
    );
    _templateUserId = resolvedTemplate.value;
    _hasMissingTemplate = resolvedTemplate.missing;
    _revoked = existing?.revoked ?? false;
  }

  @override
  void dispose() {
    _code.dispose();
    _label.dispose();
    _maxUses.dispose();
    _durationValue.dispose();
    super.dispose();
  }

  static (_DurationUnit, int) _decomposeDurationMinutes(int minutes) {
    if (minutes % 1440 == 0) return (_DurationUnit.days, minutes ~/ 1440);
    if (minutes % 60 == 0) return (_DurationUnit.hours, minutes ~/ 60);
    return (_DurationUnit.minutes, minutes);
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

  void _randomizeCode() {
    final buffer = StringBuffer();
    for (var i = 0; i < _slugLength; i++) {
      buffer.write(_slugAlphabet[_random.nextInt(_slugAlphabet.length)]);
    }
    setState(() {
      _code.text = buffer.toString();
      _codeError = null;
    });
  }

  void _selectPreset(_LinkExpiryPreset preset) {
    final now = clock.now().toUtc();
    setState(() {
      _expiryPreset = preset;
      _expiresAt = switch (preset) {
        _LinkExpiryPreset.h1 => now.add(const Duration(hours: 1)),
        _LinkExpiryPreset.h24 => now.add(const Duration(hours: 24)),
        _LinkExpiryPreset.d7 => now.add(const Duration(days: 7)),
        _LinkExpiryPreset.d30 => now.add(const Duration(days: 30)),
        _LinkExpiryPreset.never => null,
        _LinkExpiryPreset.custom => _expiresAt,
      };
    });
  }

  Future<void> _pickCustomExpiry() async {
    final now = clock.now();
    final rawInitial = _expiresAt?.toLocal() ?? now.add(const Duration(days: 7));
    final earliest = rawInitial.isBefore(now) ? rawInitial : now;
    final firstDate = earliest.subtract(const Duration(days: 1));
    final lastDate = now.add(const Duration(days: 3650));
    final initial = rawInitial.isAfter(lastDate)
        ? lastDate
        : (rawInitial.isBefore(firstDate) ? firstDate : rawInitial);
    final date = await showDatePicker(
      context: context,
      initialDate: initial,
      firstDate: firstDate,
      lastDate: lastDate,
    );
    if (date == null || !mounted) return;
    final time = await showTimePicker(
      context: context,
      initialTime: TimeOfDay.fromDateTime(initial),
    );
    if (time == null || !mounted) return;
    final local = DateTime(date.year, date.month, date.day, time.hour, time.minute);
    setState(() {
      _expiryPreset = _LinkExpiryPreset.custom;
      _expiresAt = local.toUtc();
    });
  }

  Future<void> _submit() async {
    if (_busy) return;
    final l = AppLocalizations.of(context);
    final rawCode = _code.text.trim();
    final rawLabel = _label.text.trim();

    String? codeError;
    if (_isEdit && rawCode.isEmpty) {
      codeError = l.adminInviteErrorCodeInvalid;
    }

    int? maxUses;
    String? maxUsesError;
    if (!_unlimitedUses) {
      final parsed = int.tryParse(_maxUses.text.trim());
      if (parsed == null || parsed < _maxUsesMin || parsed > _maxUsesMax) {
        maxUsesError = l.adminInviteErrorInvalidSettings;
      } else {
        maxUses = parsed;
      }
    }

    int? userDurationMinutes;
    String? durationError;
    if (_accountExpires) {
      final parsed = int.tryParse(_durationValue.text.trim());
      if (parsed == null || parsed <= 0 || parsed > _durationMinutesMax) {
        durationError = l.adminInviteErrorInvalidSettings;
      } else {
        final total = parsed * _durationUnit.factor;
        if (total < _durationMinutesMin || total > _durationMinutesMax) {
          durationError = l.adminInviteErrorInvalidSettings;
        } else {
          userDurationMinutes = total;
        }
      }
    }

    setState(() {
      _error = null;
      _codeError = codeError;
      _maxUsesError = maxUsesError;
      _durationError = durationError;
    });
    if (codeError != null || maxUsesError != null || durationError != null) {
      return;
    }

    final label = rawLabel.isEmpty ? null : rawLabel;
    final controller = ref.read(invitesAdminControllerProvider.notifier);

    setState(() => _busy = true);
    try {
      final AdminInvite saved;
      final existing = widget.existing;
      if (existing == null) {
        saved = await controller.createInvite(
          CreateInviteInput(
            code: rawCode.isEmpty ? null : rawCode,
            label: label,
            expiresAt: _expiresAt,
            maxUses: maxUses,
            userDurationMinutes: userDurationMinutes,
            templateUserId: _templateUserId,
          ),
        );
      } else {
        saved = await controller.updateInvite(
          existing.id,
          UpdateInviteInput(
            code: rawCode,
            label: label,
            expiresAt: _expiresAt,
            maxUses: maxUses,
            userDurationMinutes: userDurationMinutes,
            templateUserId: _templateUserId,
            revoked: _revoked,
          ),
        );
      }
      if (mounted) Navigator.of(context).pop(saved);
    } on Object catch (error) {
      if (!mounted) return;
      setState(() {
        switch (pluginErrorCode(error)) {
          case 'CodeTaken':
            _codeError = l.adminInviteErrorCodeTaken;
          case 'InvalidCode':
            _codeError = l.adminInviteErrorCodeInvalid;
          case 'InvalidSettings':
            _error = l.adminInviteErrorInvalidSettings;
          default:
            _error = inviteAdminErrorText(l, error);
        }
      });
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final locale = Localizations.localeOf(context);
    final title = _isEdit
        ? l.adminInviteEditorEditTitle
        : l.adminInviteEditorCreateTitle;
    final missingId = _hasMissingTemplate ? widget.existing?.templateUserId : null;

    return PopScope(
      canPop: !_busy,
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (!wfDialogHasTitleBar(context)) ...[
              Text(
                title,
                style: const TextStyle(
                  fontSize: 20,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 14),
            ],
            if (_error != null) ...[
              ErrorBanner(_error!),
              const SizedBox(height: 12),
            ],
            TextField(
              key: const Key('invite-editor-code'),
              controller: _code,
              enabled: !_busy,
              autocorrect: false,
              enableSuggestions: false,
              onChanged: (_) {
                if (_codeError != null) setState(() => _codeError = null);
              },
              decoration: InputDecoration(
                labelText: l.adminInviteFieldCode,
                helperText: l.adminInviteFieldCodeHelper,
                helperMaxLines: 2,
                errorText: _codeError,
                errorMaxLines: 2,
                suffixIcon: IconButton(
                  key: const Key('invite-editor-randomize'),
                  tooltip: l.adminInviteRandomizeCode,
                  icon: const Icon(LucideIcons.shuffle, size: 18),
                  onPressed: _busy ? null : _randomizeCode,
                ),
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              key: const Key('invite-editor-label'),
              controller: _label,
              enabled: !_busy,
              maxLength: _labelMaxLength,
              decoration: InputDecoration(
                labelText: l.adminInviteFieldLabel,
                counterText: '',
              ),
            ),
            const SizedBox(height: 14),
            Text(
              l.adminInviteFieldLinkExpiry,
              style: const TextStyle(
                color: WfColors.creamMuted,
                fontSize: 12.5,
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                _expiryChip('invite-editor-expiry-1h', '1h', _LinkExpiryPreset.h1),
                _expiryChip('invite-editor-expiry-24h', '24h', _LinkExpiryPreset.h24),
                _expiryChip('invite-editor-expiry-7d', '7d', _LinkExpiryPreset.d7),
                _expiryChip('invite-editor-expiry-30d', '30d', _LinkExpiryPreset.d30),
                _expiryChip(
                  'invite-editor-expiry-never',
                  l.adminInviteExpiryNever,
                  _LinkExpiryPreset.never,
                ),
                ChoiceChip(
                  key: const Key('invite-editor-expiry-custom'),
                  label: Text(l.adminInviteExpiryCustom),
                  selected: _expiryPreset == _LinkExpiryPreset.custom,
                  onSelected: _busy ? null : (_) => unawaited(_pickCustomExpiry()),
                ),
              ],
            ),
            if (_expiresAt != null) ...[
              const SizedBox(height: 6),
              Text(
                formatExpiryDate(_expiresAt!, locale: locale),
                style: const TextStyle(
                  color: WfColors.creamMuted,
                  fontSize: 12,
                ),
              ),
            ],
            const SizedBox(height: 14),
            Text(
              l.adminInviteFieldMaxUses,
              style: const TextStyle(
                color: WfColors.creamMuted,
                fontSize: 12.5,
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                ChoiceChip(
                  key: const Key('invite-editor-uses-1'),
                  label: const Text('1'),
                  selected: !_unlimitedUses && _maxUses.text.trim() == '1',
                  onSelected: _busy
                      ? null
                      : (_) => setState(() {
                            _unlimitedUses = false;
                            _maxUses.text = '1';
                            _maxUsesError = null;
                          }),
                ),
                ChoiceChip(
                  key: const Key('invite-editor-uses-unlimited'),
                  label: Text(l.adminInviteMaxUsesUnlimited),
                  selected: _unlimitedUses,
                  onSelected: _busy
                      ? null
                      : (_) => setState(() {
                            _unlimitedUses = true;
                            _maxUsesError = null;
                          }),
                ),
              ],
            ),
            if (!_unlimitedUses) ...[
              const SizedBox(height: 10),
              TextField(
                key: const Key('invite-editor-max-uses'),
                controller: _maxUses,
                enabled: !_busy,
                keyboardType: TextInputType.number,
                inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                onChanged: (_) => setState(() => _maxUsesError = null),
                decoration: InputDecoration(
                  labelText: l.adminInviteFieldMaxUses,
                  errorText: _maxUsesError,
                  errorMaxLines: 2,
                ),
              ),
            ],
            const SizedBox(height: 8),
            SwitchListTile(
              key: const Key('invite-editor-account-expiry-switch'),
              contentPadding: EdgeInsets.zero,
              title: Text(l.adminInviteFieldAccountExpiry),
              value: _accountExpires,
              onChanged: _busy
                  ? null
                  : (value) => setState(() {
                        _accountExpires = value;
                        _durationError = null;
                      }),
            ),
            if (_accountExpires) ...[
              const SizedBox(height: 6),
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: TextField(
                      key: const Key('invite-editor-duration-value'),
                      controller: _durationValue,
                      enabled: !_busy,
                      keyboardType: TextInputType.number,
                      inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                      onChanged: (_) {
                        if (_durationError != null) {
                          setState(() => _durationError = null);
                        }
                      },
                      decoration: InputDecoration(
                        labelText: l.adminInviteFieldDurationValue,
                        errorText: _durationError,
                        errorMaxLines: 2,
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  SizedBox(
                    width: 132,
                    child: DropdownButtonFormField<_DurationUnit>(
                      key: const Key('invite-editor-duration-unit'),
                      initialValue: _durationUnit,
                      isExpanded: true,
                      dropdownColor: WfColors.surfaceHigh,
                      onChanged: _busy
                          ? null
                          : (value) {
                              if (value != null) {
                                setState(() {
                                  _durationUnit = value;
                                  _durationError = null;
                                });
                              }
                            },
                      items: [
                        DropdownMenuItem(
                          value: _DurationUnit.minutes,
                          child: Text(l.adminInviteDurationMinutes),
                        ),
                        DropdownMenuItem(
                          value: _DurationUnit.hours,
                          child: Text(l.adminInviteDurationHours),
                        ),
                        DropdownMenuItem(
                          value: _DurationUnit.days,
                          child: Text(l.adminInviteDurationDays),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ],
            const SizedBox(height: 12),
            DropdownButtonFormField<String?>(
              key: const Key('invite-editor-template'),
              initialValue: _templateUserId,
              isExpanded: true,
              dropdownColor: WfColors.surfaceHigh,
              decoration: InputDecoration(labelText: l.adminInviteFieldTemplate),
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
                            widget.existing?.templateUserName ??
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
            if (_isEdit) ...[
              const SizedBox(height: 8),
              SwitchListTile(
                key: const Key('invite-editor-revoked'),
                contentPadding: EdgeInsets.zero,
                title: Text(l.adminInviteFieldRevoked),
                value: _revoked,
                onChanged: _busy
                    ? null
                    : (value) => setState(() => _revoked = value),
              ),
            ],
            const SizedBox(height: 20),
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
                    key: const Key('invite-editor-submit'),
                    style: FilledButton.styleFrom(minimumSize: const Size(0, 44)),
                    onPressed: _busy ? null : () => unawaited(_submit()),
                    child: Text(
                      _isEdit ? l.adminInviteSave : l.adminInviteCreate,
                    ),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _expiryChip(String key, String label, _LinkExpiryPreset preset) =>
      ChoiceChip(
        key: Key(key),
        label: Text(label),
        selected: _expiryPreset == preset,
        onSelected: _busy ? null : (_) => _selectPreset(preset),
      );

  static String _templateUserLabel(AppLocalizations l, AdminAccountUser user) {
    final badges = <String>[
      if (user.isAdmin) l.adminUsersAdmin,
      if (!user.enabled) l.adminUsersDisabled,
    ];
    if (badges.isEmpty) return user.name;
    return '${user.name} (${badges.join(', ')})';
  }
}
