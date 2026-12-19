import 'package:flutter/material.dart';

import '../../app/theme.dart';
import '../../core/social/invite_models.dart';
import '../../l10n/gen/app_localizations.dart';
import '../../ui/wf_dialog.dart';
import '../invites/invite_labels.dart';

/// Apre l'elenco degli account creati usando [invite].
Future<void> showInviteRedemptionsDialog(
  BuildContext context, {
  required AdminInvite invite,
}) {
  final l = AppLocalizations.of(context);
  return showWfDialog<void>(
    context,
    semanticLabel: l.adminInvitesRedemptions,
    compactTitle: l.adminInvitesRedemptions,
    builder: (_) => InviteRedemptionsDialog(invite: invite),
  );
}

/// Elenco delle redenzioni di un invito dentro [showWfDialog].
class InviteRedemptionsDialog extends StatelessWidget {
  const InviteRedemptionsDialog({
    super.key,
    required this.invite,
  });

  final AdminInvite invite;

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final locale = Localizations.localeOf(context);
    final redemptions = invite.redeemedBy;

    return SingleChildScrollView(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (!wfDialogHasTitleBar(context)) ...[
            Text(
              l.adminInvitesRedemptions,
              style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w600),
            ),
            const SizedBox(height: 4),
          ],
          Text(
            invite.code,
            style: const TextStyle(color: WfColors.creamMuted, fontSize: 13),
          ),
          const SizedBox(height: 16),
          if (redemptions.isEmpty)
            Text(
              l.adminInvitesRedemptionsEmpty,
              style: const TextStyle(color: WfColors.creamMuted),
            )
          else
            ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 360),
              child: ListView.separated(
                shrinkWrap: true,
                itemCount: redemptions.length,
                separatorBuilder: (_, _) =>
                    const Divider(height: 1, color: WfColors.border),
                itemBuilder: (_, index) {
                  final entry = redemptions[index];
                  return Padding(
                    padding: const EdgeInsets.symmetric(vertical: 10),
                    child: Row(
                      children: [
                        Expanded(
                          child: Text(
                            entry.username,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontWeight: FontWeight.w600),
                          ),
                        ),
                        const SizedBox(width: 12),
                        Text(
                          formatExpiryDate(entry.redeemedAt, locale: locale),
                          style: const TextStyle(
                            color: WfColors.creamMuted,
                            fontSize: 12.5,
                          ),
                        ),
                      ],
                    ),
                  );
                },
              ),
            ),
          const SizedBox(height: 20),
          Row(
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              TextButton(
                onPressed: () => Navigator.of(context).pop(),
                child: Text(MaterialLocalizations.of(context).closeButtonLabel),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
