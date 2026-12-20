import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:logging/logging.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../app/theme.dart';
import '../../core/platform/host_platform.dart';
import '../../l10n/gen/app_localizations.dart';
import '../../ui/wf_buttons.dart';
import '../update/update_controller.dart';
import 'diagnostics.dart';

final _log = Logger('diagnostics');

/// Diagnostica da incollare nelle richieste di aiuto e cartella dei log.
class SupportSection extends ConsumerWidget {
  const SupportSection({super.key});

  Future<void> _copy(BuildContext context, WidgetRef ref) async {
    final l = AppLocalizations.of(context);
    String message;
    try {
      final text = await ref.read(collectDiagnosticsProvider)();
      await Clipboard.setData(ClipboardData(text: text));
      message = l.settingsDiagnosticsCopied;
    } on Object catch (error, stack) {
      _log.warning('diagnostica non copiata', error, stack);
      message = l.settingsDiagnosticsCopyError;
    }
    if (!context.mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _removeFromMenu(BuildContext context, WidgetRef ref) async {
    final l = AppLocalizations.of(context);
    String message;
    try {
      await ref.read(removeDesktopEntryProvider)();
      message = l.settingsRemovedFromMenu;
    } on Object catch (error, stack) {
      _log.warning('voce del menu non rimossa', error, stack);
      message = l.settingsRemoveFromMenuError;
    }
    if (!context.mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(message)));
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = AppLocalizations.of(context);
    final platform = ref.watch(hostPlatformProvider);
    // Su Linux, da un'AppImage, l'app si mette da sola nel menu (spec §8.3
    // dell'app per Linux): da qui la si toglie prima di cancellare il file.
    final appImage = platform == HostPlatform.linux &&
        ref.watch(appImagePathProvider) != null;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(l.settingsSupportHint,
            style: const TextStyle(color: WfColors.creamMuted)),
        const SizedBox(height: 12),
        Wrap(
          spacing: 12,
          runSpacing: 12,
          children: [
            WfButton.secondary(
              label: l.settingsCopyDiagnostics,
              icon: LucideIcons.clipboardCopy,
              onPressed: () => unawaited(_copy(context, ref)),
            ),
            // Solo su desktop: su web e Android non c'è una cartella da aprire.
            if (platform.isDesktop)
              WfButton.secondary(
                label: l.settingsOpenLogs,
                icon: LucideIcons.folderOpen,
                onPressed: () =>
                    unawaited(ref.read(openLogsFolderProvider)()),
              ),
          ],
        ),
        if (appImage) ...[
          const SizedBox(height: 24),
          Text(l.settingsRemoveFromMenuHint,
              style: const TextStyle(color: WfColors.creamMuted)),
          const SizedBox(height: 12),
          WfButton.secondary(
            label: l.settingsRemoveFromMenu,
            icon: LucideIcons.listX,
            onPressed: () => unawaited(_removeFromMenu(context, ref)),
          ),
        ],
      ],
    );
  }
}
