import '../platform/host_platform.dart';
import '../platform/platform_info.dart' show currentHostPlatform;
import 'accessibility_animation_preference.dart';
import 'animation_preference.dart';
import 'windows_animation_pref.dart';

/// Su Windows si legge la preferenza con `SystemParametersInfoW`; su Linux,
/// Android e Android TV il motore la passa tramite `disableAnimations`.
AnimationPreference createAnimationPreference({HostPlatform? platform}) =>
    (platform ?? currentHostPlatform()) == HostPlatform.windows
        ? WindowsAnimationPreference()
        : AccessibilityAnimationPreference();
