import '../platform/host_platform.dart';
import '../platform/platform_info.dart' show currentHostPlatform;
import 'accessibility_animation_preference.dart';
import 'animation_preference.dart';
import 'windows_animation_pref.dart';

/// Su Linux il motore passa la preferenza del desktop a `disableAnimations`;
/// su Windows no, e si legge con `SystemParametersInfoW`.
AnimationPreference createAnimationPreference({HostPlatform? platform}) =>
    (platform ?? currentHostPlatform()) == HostPlatform.linux
        ? AccessibilityAnimationPreference()
        : WindowsAnimationPreference();
