import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:wonderflix/l10n/gen/app_localizations.dart';

void main() {
  test('stringhe del Piano 6a', () {
    final it = lookupAppLocalizations(const Locale('it'));
    final en = lookupAppLocalizations(const Locale('en'));
    expect(it.settingsAnimations, 'Animazioni');
    expect(it.settingsAnimationsSystem, 'Come Windows');
    expect(it.settingsAnimationsFull, 'Complete');
    expect(it.settingsAnimationsReduced, 'Ridotte');
    expect(en.settingsAnimationsSystem, 'Same as Windows');
    expect(en.settingsAnimationsReduced, 'Reduced');
    expect(it.settingsAnimationsSystemWeb, 'Come il sistema');
    expect(en.settingsAnimationsSystemWeb, 'Same as system');
    expect(it.settingsAnimationsSystemLinux, 'Come il sistema');
    expect(en.settingsAnimationsSystemLinux, 'Same as system');
    expect(it.settingsAnimationsHintLinux, contains('desktop'));
    expect(en.settingsAnimationsHintLinux, contains('desktop'));
    // Il portachiavi su Linux (spec §6.8 dell'app per Linux).
    expect(it.loginKeyringMissing, startsWith('Serve un portachiavi'));
    expect(en.loginKeyringMissing, startsWith('A keyring is needed'));
    expect(en.loginKeyringMissing, contains('KWallet or GNOME Keyring'));
  });
}
