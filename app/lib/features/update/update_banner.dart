import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../app/theme.dart';
import '../../l10n/gen/app_localizations.dart';
import '../../ui/wf_buttons.dart';
import 'release_info.dart';
import 'release_notes.dart';

/// Barra "Aggiornamento pronto" in basso, con le note apribili.
class UpdateBanner extends StatefulWidget {
  const UpdateBanner({
    super.key,
    required this.release,
    required this.onRestart,
    required this.onLater,
    this.onOpenReleasePage,
    this.isAndroid = false,
    this.installPermissionNeeded = false,
  });

  final ReleaseInfo release;
  final VoidCallback onRestart;
  final VoidCallback onLater;

  /// Se c'è, l'AppImage non si può sostituire (`UpdateState.manual`): al posto
  /// di "Riavvia ora" si apre la pagina della release.
  final VoidCallback? onOpenReleasePage;

  /// Su Android mobile si avvia l'installer APK: "Aggiorna ora" con icona
  /// download al posto di "Riavvia ora".
  final bool isAndroid;

  /// Android non consente ancora di installare app sconosciute: mostra il
  /// suggerimento per abilitarlo e ripremere Aggiorna.
  final bool installPermissionNeeded;

  @override
  State<UpdateBanner> createState() => _UpdateBannerState();
}

class _UpdateBannerState extends State<UpdateBanner> {
  bool _notesOpen = false;

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final notes = widget.release
        .notesForLanguage(Localizations.localeOf(context).languageCode);
    final openPage = widget.onOpenReleasePage;
    final version = widget.release.version.toString();
    return ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 760),
      child: Material(
        color: WfColors.surfaceHigh,
        elevation: 8,
        borderRadius: BorderRadius.circular(10),
        // Tab percorre prima i pulsanti della barra, poi il resto dell'app.
        child: FocusTraversalGroup(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (_notesOpen && notes.isNotEmpty) ...[
                  ConstrainedBox(
                    constraints: const BoxConstraints(maxHeight: 260),
                    child: SingleChildScrollView(
                        child: ReleaseNotes(markdown: notes)),
                  ),
                  const SizedBox(height: 12),
                ],
                // Sotto 640 il titolo ha una riga per sé, i pulsanti un'altra.
                // "Apri la pagina della release" non sta in una riga nemmeno
                // a 760: lì sempre due righe.
                LayoutBuilder(builder: (context, box) {
                  final title = [
                    const Icon(LucideIcons.download, color: WfColors.gold),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Text(
                        openPage == null
                            ? l.updateReadyTitle(version)
                            : l.updateAvailableTitle(version),
                        style: const TextStyle(fontWeight: FontWeight.w600),
                      ),
                    ),
                  ];
                  final notesButton = TextButton(
                    onPressed: () => setState(() => _notesOpen = !_notesOpen),
                    child: Text(l.updateWhatsNew),
                  );
                  final actions = [
                    TextButton(
                        onPressed: widget.onLater, child: Text(l.updateLater)),
                    const SizedBox(width: 8),
                    if (openPage == null)
                      WfButton.primary(
                        label: widget.isAndroid
                            ? l.updateInstallNow
                            : l.updateRestartNow,
                        icon: widget.isAndroid
                            ? LucideIcons.download
                            : LucideIcons.rotateCw,
                        onPressed: widget.onRestart,
                      )
                    else
                      WfButton.primary(
                        label: l.updateOpenReleasePage,
                        icon: LucideIcons.externalLink,
                        onPressed: openPage,
                      ),
                  ];
                  if (openPage == null && box.maxWidth >= 640) {
                    return Row(children: [
                      ...title,
                      if (notes.isNotEmpty) notesButton,
                      ...actions,
                    ]);
                  }
                  return Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Row(children: title),
                      const SizedBox(height: 8),
                      // Wrap: se i pulsanti non stanno in una riga vanno a capo.
                      Wrap(
                        alignment: WrapAlignment.end,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          if (notes.isNotEmpty) notesButton,
                          actions.first,
                          actions.last,
                        ],
                      ),
                    ],
                  );
                }),
                if (widget.installPermissionNeeded) ...[
                  const SizedBox(height: 8),
                  Text(
                    l.tvUpdatePermission,
                    style: const TextStyle(
                      color: WfColors.creamMuted,
                      fontSize: 12.5,
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}
