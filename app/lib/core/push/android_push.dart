import 'package:flutter/services.dart';

import 'web_push.dart';

/// Trasporto push nativo su Android mobile tramite Firebase Cloud Messaging.
class AndroidFcmPush implements WebPush {
  AndroidFcmPush({
    this.channel = const MethodChannel('wonderflix/push'),
    Stream<dynamic>? tokens,
  }) : _tokens = tokens;

  static const _tokenChannel = EventChannel('wonderflix/push/tokens');

  final MethodChannel channel;
  final Stream<dynamic>? _tokens;
  Stream<String>? _tokenRefreshes;

  @override
  String get scope => 'android-fcm';

  @override
  bool get isFcm => true;

  @override
  Stream<String> get tokenRefreshes => _tokenRefreshes ??=
      (_tokens ?? _tokenChannel.receiveBroadcastStream())
          .where((event) => event is String && event.isNotEmpty)
          .cast<String>();

  @override
  Future<PushAvailability> availability() async {
    try {
      return switch (await channel.invokeMethod<Object?>('availability')) {
        'denied' => PushAvailability.denied,
        'ready' => PushAvailability.ready,
        'active' => PushAvailability.active,
        _ => PushAvailability.unsupported,
      };
    } on PlatformException {
      return PushAvailability.unsupported;
    } on MissingPluginException {
      return PushAvailability.unsupported;
    }
  }

  @override
  Future<PushKeys?> subscribe(String vapidPublicKey) async {
    final token = await channel.invokeMethod<String>('subscribe');
    if (token == null || token.isEmpty) return null;
    return PushKeys(endpoint: token, p256dh: '', auth: '');
  }

  @override
  Future<void> unsubscribeBrowser() async {
    try {
      await channel.invokeMethod<void>('deleteToken');
    } on PlatformException {
      // Difensivo: la rimozione lato nativo non deve bloccare l'uscita.
    } on MissingPluginException {
      // Plugin nativo non disponibile.
    }
  }

  @override
  Future<String?> consumePendingToken() async {
    try {
      final token = await channel.invokeMethod<String>('consumePendingToken');
      return token == null || token.isEmpty ? null : token;
    } on PlatformException {
      return null;
    } on MissingPluginException {
      return null;
    }
  }
}
