import 'package:flutter_test/flutter_test.dart';
import 'package:wonderflix/core/platform/host_platform.dart';
import 'package:wonderflix/core/system/accessibility_animation_preference.dart';
import 'package:wonderflix/core/system/default_animation_preference.dart';
import 'package:wonderflix/core/system/windows_animation_pref.dart';

void main() {
  test('createAnimationPreference: Windows legge user32, Linux il motore', () {
    expect(createAnimationPreference(platform: HostPlatform.windows),
        isA<WindowsAnimationPreference>());
    expect(createAnimationPreference(platform: HostPlatform.linux),
        isA<AccessibilityAnimationPreference>());
  });

  testWidgets('AccessibilityAnimationPreference segue disableAnimations',
      (tester) async {
    final preference =
        AccessibilityAnimationPreference(tester.platformDispatcher);
    expect(preference.animationsEnabled(), isTrue);
    tester.platformDispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures(disableAnimations: true);
    addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
    expect(preference.animationsEnabled(), isFalse);
  });
}
