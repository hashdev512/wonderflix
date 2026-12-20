import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/theme.dart';
import '../../core/platform/host_platform.dart';
import '../../core/push/web_push.dart';
import '../../l10n/gen/app_localizations.dart';
import '../social/social_providers.dart';
import 'device_push_controller.dart';
import 'notification_prefs_controller.dart';

/// In cima a Impostazioni → Notifiche: le push su questo dispositivo. Nel
/// sito usa la Push API; su Android mobile usa Firebase Cloud Messaging.
class DevicePushTile extends ConsumerWidget {
  const DevicePushTile({super.key, this.inBrowser = kIsWeb});

  /// Nei test si prova anche il riquadro del sito.
  final bool inBrowser;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final isAndroid = ref.watch(hostPlatformProvider) == HostPlatform.android;
    return inBrowser || isAndroid
        ? _DevicePushTile(android: isAndroid && !inBrowser)
        : const SizedBox.shrink();
  }
}

class _DevicePushTile extends ConsumerWidget {
  const _DevicePushTile({required this.android});

  final bool android;

  Future<void> _run(BuildContext context, Future<bool> action) async {
    final l = AppLocalizations.of(context);
    final messenger = ScaffoldMessenger.maybeOf(context);
    if (!await action) {
      messenger?.showSnackBar(
          SnackBar(content: Text(l.settingsShareActivitySaveError)));
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = AppLocalizations.of(context);
    final pushWidget = ref.watch(webPushProvider);
    Widget note(String text) =>
        Text(text, style: const TextStyle(color: WfColors.creamMuted));
    if (pushWidget.isFcm) {
      final fcmReady =
          ref.watch(socialAvailabilityProvider.select((f) => f.fcmPush)) &&
              ref.watch(notificationPrefsProvider
                  .select((s) => s.value?.fcmAvailable == true));
      if (!fcmReady) {
        return Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: note(
            android ? l.devicePushUnsupportedAndroid : l.devicePushUnsupported,
          ),
        );
      }
      // Se `devicePushProvider` era stato creato prima delle preferenze (es.
      // da `fcmTokenSyncProvider`), lo rivalida ora che FCM è pronto.
      final controller = ref.read(devicePushProvider.notifier);
      if (controller.isFcmGated) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (context.mounted && controller.isFcmGated) {
            ref.invalidate(devicePushProvider);
          }
        });
      }
    }
    final availability = ref.watch(devicePushProvider).value;
    if (availability == null) return const SizedBox.shrink();
    final push = ref.read(devicePushProvider.notifier);
    final child = switch (availability) {
      PushAvailability.unsupported => note(
          android ? l.devicePushUnsupportedAndroid : l.devicePushUnsupported,
        ),
      PushAvailability.needsHomeScreen => note(l.devicePushNeedsHomeScreen),
      PushAvailability.denied => note(l.devicePushDenied),
      PushAvailability.ready => Align(
          alignment: Alignment.centerLeft,
          child: FilledButton(
            // Nessun await prima di activate: su iOS il permesso si chiede
            // solo dentro il tocco.
            onPressed: () => unawaited(_run(context, push.activate())),
            child: Text(l.devicePushActivate),
          ),
        ),
      PushAvailability.active => Row(
          children: [
            Expanded(child: Text(l.devicePushActive)),
            TextButton(
              onPressed: () => unawaited(_run(context, push.deactivate())),
              child: Text(l.devicePushDeactivate),
            ),
          ],
        ),
    };
    return Padding(padding: const EdgeInsets.only(bottom: 8), child: child);
  }
}
