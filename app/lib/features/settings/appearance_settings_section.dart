import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/platform/host_platform.dart';
import '../../l10n/gen/app_localizations.dart';
import '../admin/admin_kit.dart';
import 'appearance_settings.dart';
import 'locale_controller.dart';
import 'settings_kit.dart';

/// Sezione App: lingua dell'app e "Animazioni" (spec C §4.3).
class AppearanceSettingsSection extends ConsumerWidget {
  const AppearanceSettingsSection({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = AppLocalizations.of(context);
    final setting = ref.watch(motionSettingProvider);
    final locale = ref.watch(localeProvider);
    final (systemLabel, systemHint) = switch (ref.watch(hostPlatformProvider)) {
      HostPlatform.web => (
          l.settingsAnimationsSystemWeb,
          l.settingsAnimationsHintWeb
        ),
      HostPlatform.android => (
          l.settingsAnimationsSystemAndroid,
          l.settingsAnimationsHintAndroid
        ),
      HostPlatform.linux => (
          l.settingsAnimationsSystemLinux,
          l.settingsAnimationsHintLinux
        ),
      HostPlatform.windows ||
      HostPlatform.androidTv =>
        (l.settingsAnimationsSystem, l.settingsAnimationsHint),
    };
    return AdminList(
      children: [
        SettingsRow(
          label: l.settingsLanguageApp,
          wideTrailing: true,
          trailing: SegmentedButton<String>(
            showSelectedIcon: false,
            segments: [
              ButtonSegment(
                  value: 'system', label: Text(l.settingsLanguageSystem)),
              const ButtonSegment(value: 'it', label: Text('Italiano')),
              const ButtonSegment(value: 'en', label: Text('English')),
            ],
            selected: {locale?.languageCode ?? 'system'},
            onSelectionChanged: (selection) {
              final code = selection.first;
              unawaited(ref
                  .read(localeProvider.notifier)
                  .set(code == 'system' ? null : Locale(code)));
            },
          ),
        ),
        SettingsRow(
          label: l.settingsAnimations,
          hint: systemHint,
          wideTrailing: true,
          trailing: SegmentedButton<MotionSetting>(
            key: const Key('appearance-motion'),
            showSelectedIcon: false,
            segments: [
              ButtonSegment(
                  value: MotionSetting.system,
                  label: Text(systemLabel)),
              ButtonSegment(
                  value: MotionSetting.full,
                  label: Text(l.settingsAnimationsFull)),
              ButtonSegment(
                  value: MotionSetting.reduced,
                  label: Text(l.settingsAnimationsReduced)),
            ],
            selected: {setting},
            onSelectionChanged: (selection) => unawaited(
                ref.read(motionSettingProvider.notifier).set(selection.first)),
          ),
        ),
      ],
    );
  }
}
