import 'dart:async';

import 'package:flutter/services.dart';

import 'player_window.dart';

/// Finestra del player su Android mobile (telefono e tablet): lo schermo
/// intero usa la modalità immersiva delle barre di sistema e blocca
/// l'orientamento solo su richiesta del player.
class AndroidMobilePlayerWindow implements PlayerWindow {
  bool _fullscreen = false;

  @override
  bool get supportsFullScreen => true;

  @override
  Future<bool> isFullScreen() async => _fullscreen;

  @override
  Future<void> setFullScreen(bool value) async {
    _fullscreen = value;
    await SystemChrome.setEnabledSystemUIMode(
      value ? SystemUiMode.immersiveSticky : SystemUiMode.edgeToEdge,
    );
  }

  @override
  Stream<bool> get fullScreenChanges => const Stream.empty();

  @override
  Future<void> lockLandscape() => SystemChrome.setPreferredOrientations(const [
        DeviceOrientation.landscapeLeft,
        DeviceOrientation.landscapeRight,
      ]);

  @override
  Future<void> unlockOrientation() =>
      SystemChrome.setPreferredOrientations(const []);

  @override
  Future<void> setPreventClose(bool value) async {}

  @override
  Future<void> hide() async {}

  @override
  Future<void> destroy() => SystemNavigator.pop();

  @override
  void addCloseListener(Future<void> Function() onClose) {}

  @override
  void removeCloseListener(Future<void> Function() onClose) {}
}
