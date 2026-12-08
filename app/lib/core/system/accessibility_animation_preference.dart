import 'dart:ui' show PlatformDispatcher;

import 'animation_preference.dart';

/// Segue `disableAnimations` del motore Flutter. Nel browser è
/// `prefers-reduced-motion`; su Linux il motore legge
/// `org.gnome.desktop.interface enable-animations` dal portale (spec §6.4).
class AccessibilityAnimationPreference implements AnimationPreference {
  /// [dispatcher] si sostituisce nei test.
  AccessibilityAnimationPreference([PlatformDispatcher? dispatcher])
      : _dispatcher = dispatcher ?? PlatformDispatcher.instance;

  final PlatformDispatcher _dispatcher;

  @override
  bool animationsEnabled() =>
      !_dispatcher.accessibilityFeatures.disableAnimations;
}
