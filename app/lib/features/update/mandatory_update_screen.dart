import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../app/theme.dart';
import '../../l10n/gen/app_localizations.dart';
import '../../ui/form_factor.dart';
import '../../ui/wf_buttons.dart';
import 'release_notes.dart';
import 'tv_update_tile.dart';
import 'update_controller.dart';

/// Schermata bloccante: la versione installata è sotto `min-version`.
class MandatoryUpdateScreen extends StatelessWidget {
  const MandatoryUpdateScreen({
    super.key,
    required this.update,
    required this.onInstall,
    required this.onRetry,
    required this.onOpenReleasePage,
    this.releasePageOnFailure = false,
    this.isAndroidMobile = false,
  });

  final UpdateState update;
  final VoidCallback onInstall;
  final VoidCallback onRetry;

  /// Caso [UpdateState.manual]: niente download, si aggiorna dal browser.
  final VoidCallback onOpenReleasePage;

  /// Su Linux e Android mobile anche col download fallito c'è "Apri la pagina
  /// della release", accanto a "Riprova": un errore che si ripete non lascia
  /// l'app bloccata.
  final bool releasePageOnFailure;

  /// Su Android mobile mostra il suggerimento per reinstallare dall'ultimo APK.
  final bool isAndroidMobile;

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final release = update.release!;
    final notes =
        release.notesForLanguage(Localizations.localeOf(context).languageCode);
    final progress = update.progress;
    final tv = FormFactor.of(context).tv;
    const muted = TextStyle(color: WfColors.creamMuted);
    return Material(
      color: WfColors.bg,
      child: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(32),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 600),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Icon(LucideIcons.download,
                      color: WfColors.gold, size: 40),
                  const SizedBox(height: 16),
                  Text(l.updateRequiredTitle, style: WfText.display(36)),
                  const SizedBox(height: 8),
                  Text(l.updateRequiredBody(release.version.toString()),
                      style: const TextStyle(color: WfColors.creamMuted)),
                  if (notes.isNotEmpty) ...[
                    const SizedBox(height: 24),
                    ConstrainedBox(
                      constraints: const BoxConstraints(maxHeight: 280),
                      child: SingleChildScrollView(
                          child: ReleaseNotes(markdown: notes)),
                    ),
                  ],
                  const SizedBox(height: 24),
                  if (update.manual)
                    Text(l.updateManualHint, style: muted)
                  else if (update.failed)
                    Text(l.updateDownloadFailed,
                        style: const TextStyle(color: WfColors.error))
                  else if (!update.ready) ...[
                    // A 0% la barra gira: "0%" direbbe che non si muove niente.
                    LinearProgressIndicator(
                        value: progress == 0 ? null : progress),
                    const SizedBox(height: 8),
                    Text(progress == null || progress == 0
                        ? l.updateDownloadingStarted
                        : l.updateDownloading((progress * 100).round())),
                  ],
                  const SizedBox(height: 16),
                  // Chiavi diverse: il pulsante si ricrea quando diventa
                  // attivo e l'autofocus scatta di nuovo (Invio lo preme).
                  if (update.manual)
                    WfButton.primary(
                        key: const ValueKey('release-page'),
                        label: l.updateOpenReleasePage,
                        icon: LucideIcons.externalLink,
                        autofocus: true,
                        onPressed: onOpenReleasePage)
                  else if (update.failed)
                    Wrap(
                      spacing: 12,
                      runSpacing: 12,
                      children: [
                        WfButton.primary(
                            key: const ValueKey('retry'),
                            label: l.retry,
                            icon: LucideIcons.refreshCw,
                            autofocus: true,
                            onPressed: onRetry),
                        if (releasePageOnFailure)
                          WfButton.secondary(
                              key: const ValueKey('failed-release-page'),
                              label: l.updateOpenReleasePage,
                              icon: LucideIcons.externalLink,
                              onPressed: onOpenReleasePage),
                      ],
                    )
                  else
                    WfButton.primary(
                      key: ValueKey('install-${update.ready}'),
                      label: l.updateInstallNow,
                      icon: LucideIcons.download,
                      autofocus: true,
                      onPressed: update.ready ? onInstall : null,
                    ),
                  if (update.installPermissionNeeded) ...[
                    const SizedBox(height: 16),
                    Text(l.tvUpdatePermission, style: muted),
                  ],
                  // Firma diversa o installer che non va: l'uscita c'è sempre.
                  if (tv) ...[
                    const SizedBox(height: 16),
                    Text(tvReinstallHint(l), style: muted),
                  ] else if (isAndroidMobile) ...[
                    const SizedBox(height: 16),
                    Text(l.androidUpdateReinstallHint, style: muted),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
