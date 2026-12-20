import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:wonderflix/app/providers.dart';
import 'package:wonderflix/core/platform/host_platform.dart';
import 'package:wonderflix/features/settings/appearance_settings_section.dart';

import '../../support/pump_app.dart';

void main() {
  testWidgets('sceglie "Ridotte" e lo salva', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    await pumpApp(
      tester,
      const Scaffold(body: AppearanceSettingsSection()),
      overrides: [sharedPreferencesProvider.overrideWithValue(prefs)],
    );
    expect(find.text('Animazioni'), findsOneWidget);
    expect(find.text('Come Windows'), findsOneWidget);
    await tester.tap(find.text('Ridotte'));
    await tester.pumpAndSettle();
    expect(prefs.getString('appearance.motion'), 'reduced');
  });

  testWidgets('su Linux: «Come il sistema» e il suggerimento del desktop',
      (tester) async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    await pumpApp(
      tester,
      const Scaffold(body: AppearanceSettingsSection()),
      overrides: [
        sharedPreferencesProvider.overrideWithValue(prefs),
        hostPlatformProvider.overrideWithValue(HostPlatform.linux),
      ],
    );
    expect(find.text('Come il sistema'), findsOneWidget);
    expect(find.text('Come Windows'), findsNothing);
    expect(find.textContaining('desktop'), findsOneWidget);
  });

  testWidgets('su Android: «Come il sistema» e il suggerimento accessibilità',
      (tester) async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    await pumpApp(
      tester,
      const Scaffold(body: AppearanceSettingsSection()),
      overrides: [
        sharedPreferencesProvider.overrideWithValue(prefs),
        hostPlatformProvider.overrideWithValue(HostPlatform.android),
      ],
    );
    expect(find.text('Come il sistema'), findsOneWidget);
    expect(find.text('Come Windows'), findsNothing);
    expect(find.textContaining('Rimuovi animazioni'), findsOneWidget);
    expect(find.textContaining('accessibilità di Android'), findsOneWidget);
  });

  testWidgets('la lingua dell\'app sta nella sezione e si salva', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    await pumpApp(
      tester,
      const Scaffold(body: AppearanceSettingsSection()),
      overrides: [sharedPreferencesProvider.overrideWithValue(prefs)],
    );
    expect(find.text('Lingua dell\'app'), findsOneWidget);
    await tester.tap(find.text('English'));
    await tester.pump();
    expect(prefs.getString('locale'), 'en');
  });
}
