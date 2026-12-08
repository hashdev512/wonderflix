import '../platform/host_platform.dart';
import 'accessibility_animation_preference.dart';
import 'animation_preference.dart';

/// Nel browser vale `prefers-reduced-motion`, che Flutter passa come
/// `disableAnimations`.
AnimationPreference createAnimationPreference({HostPlatform? platform}) =>
    AccessibilityAnimationPreference();
