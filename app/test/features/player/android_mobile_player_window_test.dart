import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:wonderflix/features/player/android_mobile_player_window.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late List<MethodCall> calls;

  setUp(() {
    calls = <MethodCall>[];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, (call) async {
          calls.add(call);
          return null;
        });
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, null);
  });

  test('supportsFullScreen è true e inizialmente non è a schermo intero', () async {
    final window = AndroidMobilePlayerWindow();
    expect(window.supportsFullScreen, isTrue);
    expect(await window.isFullScreen(), isFalse);
  });

  test('setFullScreen(true) attiva immersiveSticky e aggiorna isFullScreen',
      () async {
    final window = AndroidMobilePlayerWindow();
    await window.setFullScreen(true);

    expect(await window.isFullScreen(), isTrue);
    expect(calls, hasLength(1));
    expect(calls.single.method, 'SystemChrome.setEnabledSystemUIMode');
    expect(calls.single.arguments, 'SystemUiMode.immersiveSticky');
  });

  test('setFullScreen(false) ripristina edgeToEdge e aggiorna isFullScreen',
      () async {
    final window = AndroidMobilePlayerWindow();
    await window.setFullScreen(true);
    calls.clear();

    await window.setFullScreen(false);

    expect(await window.isFullScreen(), isFalse);
    expect(calls, hasLength(1));
    expect(calls.single.method, 'SystemChrome.setEnabledSystemUIMode');
    expect(calls.single.arguments, 'SystemUiMode.edgeToEdge');
  });

  test('lockLandscape blocca l\'orientamento in orizzontale', () async {
    final window = AndroidMobilePlayerWindow();
    await window.lockLandscape();

    expect(calls, hasLength(1));
    expect(calls.single.method, 'SystemChrome.setPreferredOrientations');
    expect(calls.single.arguments, [
      'DeviceOrientation.landscapeLeft',
      'DeviceOrientation.landscapeRight',
    ]);
  });

  test('unlockOrientation sblocca la rotazione con lista vuota', () async {
    final window = AndroidMobilePlayerWindow();
    await window.unlockOrientation();

    expect(calls, hasLength(1));
    expect(calls.single.method, 'SystemChrome.setPreferredOrientations');
    expect(calls.single.arguments, isEmpty);
  });

  test('fullScreenChanges non emette eventi', () async {
    final window = AndroidMobilePlayerWindow();
    var emitted = false;
    final sub = window.fullScreenChanges.listen((_) => emitted = true);
    await window.setFullScreen(true);
    await window.setFullScreen(false);
    await Future<void>.delayed(Duration.zero);
    await sub.cancel();

    expect(emitted, isFalse);
  });

  test('setPreventClose, hide e ascoltatori di chiusura sono no-op', () async {
    final window = AndroidMobilePlayerWindow();
    Future<void> onClose() async {}

    await window.setPreventClose(true);
    await window.setPreventClose(false);
    await window.hide();
    window.addCloseListener(onClose);
    window.removeCloseListener(onClose);

    expect(calls, isEmpty);
  });

  test('destroy chiude l\'app con SystemNavigator.pop', () async {
    final window = AndroidMobilePlayerWindow();
    await window.destroy();

    expect(calls, hasLength(1));
    expect(calls.single.method, 'SystemNavigator.pop');
  });
}
