import 'dart:async';

import 'package:flutter/services.dart';
import 'package:logging/logging.dart';

import 'media_session.dart';

final _log = Logger('media_session');

/// [MediaSession] sul pannello media nativo di Android (Media3 + `MediaStyle`
/// in Kotlin, dietro i canali `wonderflix/media_session` e
/// `wonderflix/media_session/buttons`).
class AndroidMediaSession implements MediaSession {
  AndroidMediaSession({
    MethodChannel channel = const MethodChannel('wonderflix/media_session'),
    Stream<dynamic>? buttons,
  }) : _channel = channel,
       _buttonsSource = buttons {
    _buttonsController = StreamController<MediaButton>.broadcast(
      onListen: _ensureListening,
    );
  }

  final MethodChannel _channel;
  Stream<dynamic>? _buttonsSource;
  late final StreamController<MediaButton> _buttonsController;
  StreamSubscription<dynamic>? _subscription;
  bool _disposed = false;

  void _ensureListening() {
    if (_disposed || _subscription != null) return;
    final source = _buttonsSource ??= const EventChannel(
      'wonderflix/media_session/buttons',
    ).receiveBroadcastStream();
    _subscription = source.listen(_onButton, onError: _onButtonError);
  }

  void _onButton(dynamic event) {
    if (_disposed || _buttonsController.isClosed) return;
    final button = _mapButton(event);
    if (button != null) _buttonsController.add(button);
  }

  void _onButtonError(Object error) {
    _log.warning('pannello media (pulsanti): $error');
  }

  static MediaButton? _mapButton(dynamic event) => switch (event) {
    'play' => MediaButton.play,
    'pause' => MediaButton.pause,
    'next' => MediaButton.next,
    'previous' => MediaButton.previous,
    'stop' => MediaButton.stop,
    _ => null,
  };

  Future<void> _invoke(String method, [Map<String, Object?>? arguments]) {
    if (_disposed) return Future.value();
    return _invokeRaw(method, arguments);
  }

  Future<void> _invokeRaw(
    String method, [
    Map<String, Object?>? arguments,
  ]) async {
    try {
      await _channel.invokeMethod<void>(method, arguments);
    } on PlatformException catch (e) {
      // Il pannello è accessorio: un suo errore non deve fermare il player.
      _log.warning('pannello media ($method): $e');
    } on MissingPluginException catch (e) {
      _log.warning('pannello media ($method): $e');
    }
  }

  @override
  bool get handlesMediaKeys => true;

  @override
  Future<void> setMetadata({
    required String title,
    String? subtitle,
    String? thumbnailUrl,
  }) => _invoke('setMetadata', {
    'title': title,
    'subtitle': subtitle,
    'thumbnailUrl': thumbnailUrl,
  });

  @override
  Future<void> setPlaying(bool playing) =>
      _invoke('setPlaying', {'playing': playing});

  @override
  Future<void> setTimeline({
    required Duration position,
    required Duration duration,
  }) => _invoke('setTimeline', {
    'positionMs': position.inMilliseconds,
    'durationMs': duration.inMilliseconds,
  });

  @override
  Future<void> setNextEnabled(bool enabled) =>
      _invoke('setNextEnabled', {'enabled': enabled});

  @override
  Future<void> setPreviousEnabled(bool enabled) =>
      _invoke('setPreviousEnabled', {'enabled': enabled});

  /// Il pannello media di Android non mostra il watch party.
  @override
  Future<void> setParty(int? members) async {}

  /// Broadcast: durante il passaggio all'episodio successivo ascoltano due
  /// schermate.
  @override
  Stream<MediaButton> get buttons => _buttonsController.stream;

  @override
  Future<void> clear() => _invoke('clear');

  @override
  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    final subscription = _subscription;
    _subscription = null;
    await subscription?.cancel();
    await _invokeRaw('dispose');
    await _buttonsController.close();
  }
}
