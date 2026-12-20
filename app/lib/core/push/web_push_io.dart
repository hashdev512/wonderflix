import '../platform/host_platform.dart';
import '../platform/platform_info.dart';
import 'android_push.dart';
import 'web_push.dart';

/// Su Android mobile usa FCM nativo; su desktop e Android TV niente push.
WebPush createWebPush({HostPlatform? platform}) =>
    (platform ?? currentHostPlatform()) == HostPlatform.android
        ? AndroidFcmPush()
        : const _NoWebPush();

class _NoWebPush implements WebPush {
  const _NoWebPush();

  @override
  String get scope => '/';

  @override
  bool get isFcm => false;

  @override
  Stream<String> get tokenRefreshes => const Stream.empty();

  @override
  Future<PushAvailability> availability() async => PushAvailability.unsupported;

  @override
  Future<PushKeys?> subscribe(String vapidPublicKey) async => null;

  @override
  Future<void> unsubscribeBrowser() async {}

  @override
  Future<String?> consumePendingToken() async => null;
}
