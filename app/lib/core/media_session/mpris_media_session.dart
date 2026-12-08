import 'dart:async';

import 'package:clock/clock.dart';
import 'package:dbus/dbus.dart';
import 'package:logging/logging.dart';

import 'media_session.dart';
import 'mpris_mapping.dart';

final _log = Logger('mpris');

/// [MediaSession] sul pannello media di Linux (MPRIS, spec §6.1): il widget
/// multimediale di Plasma o di GNOME, la schermata di blocco e i tasti
/// multimediali della tastiera.
///
/// Sul bus di sessione col nome [mprisBusName] dall'avvio a [dispose]:
/// [clear] svuota il pannello ma il nome resta.
class MprisMediaSession implements MediaSession {
  MprisMediaSession._(this._client);

  /// Oltre questo tempo il bus si considera assente: l'avvio dell'app non
  /// deve restare appeso a un bus che non risponde.
  static const _timeout = Duration(seconds: 5);

  /// Scarto tra la posizione data dal player e quella prevista oltre il
  /// quale c'è stato un salto (`Seeked`). Sotto, sono aggiornamenti in
  /// ritardo o un breve buffering.
  static const _seekThreshold = Duration(milliseconds: 1500);

  /// Si registra sul bus di sessione ([client], nei test un bus finto o
  /// privato). `null` se il bus non c'è o il nome è già preso: l'app usa
  /// allora [NoopMediaSession]. La sessione è proprietaria del client e lo
  /// chiude in [dispose] (o subito, se non parte).
  ///
  /// [raise] porta la finestra in primo piano (metodo `Raise`).
  static Future<MprisMediaSession?> start({
    DBusClient? client,
    required Future<void> Function() raise,
  }) async {
    DBusClient? bus;
    try {
      bus = client ?? DBusClient.session();
      final session = MprisMediaSession._(bus);
      // Prima l'oggetto, poi il nome: chi vede comparire il nome trova
      // subito le interfacce.
      await bus.registerObject(_MprisObject(session, raise)).timeout(_timeout);
      final reply = await bus.requestName(mprisBusName,
          flags: {DBusRequestNameFlag.doNotQueue}).timeout(_timeout);
      if (reply != DBusRequestNameReply.primaryOwner &&
          reply != DBusRequestNameReply.alreadyOwner) {
        _log.warning('$mprisBusName è già di un altro processo');
        await _close(bus);
        return null;
      }
      _log.info('pannello media MPRIS pronto');
      return session;
    } on Object catch (e) {
      _log.warning('MPRIS non disponibile: $e');
      if (bus != null) await _close(bus);
      return null;
    }
  }

  static Future<void> _close(DBusClient bus) async {
    try {
      await bus.close().timeout(_timeout);
    } on Object catch (e) {
      _log.fine('chiusura del bus: $e');
    }
  }

  final DBusClient _client;

  /// L'oggetto sul bus; lo assegna il suo costruttore.
  _MprisObject? _object;
  final _buttons = StreamController<MediaButton>.broadcast();
  bool _disposed = false;

  var _status = MprisPlaybackStatus.stopped;
  var _metadata = const <String, DBusValue>{};
  var _canGoNext = false;
  var _canGoPrevious = false;

  /// Numero dell'elemento attuale, per il trackid: cresce a ogni
  /// [setMetadata].
  var _track = 0;

  /// L'elemento attuale (`null` dopo [clear]): i metadati si rifanno quando
  /// arriva la sua durata.
  ({String title, String? subtitle, String? artUrl})? _item;
  Duration? _length;

  /// Ultima posizione data dal player e quando: in riproduzione la
  /// posizione chiesta dai client avanza da qui.
  var _position = Duration.zero;
  var _positionAt = clock.now();

  MprisPlayerState get _state => MprisPlayerState(
        status: _status,
        metadata: _metadata,
        canGoNext: _canGoNext,
        canGoPrevious: _canGoPrevious,
      );

  Duration get _currentPosition => mprisPosition(
        reported: _position,
        elapsed: clock.now().difference(_positionAt),
        playing: _status == MprisPlaybackStatus.playing,
        length: _length,
      );

  void _setPosition(Duration position) {
    _position = position;
    _positionAt = clock.now();
  }

  void _rebuildMetadata() {
    final item = _item;
    _metadata = item == null
        ? const {}
        : mprisMetadata(
            track: _track,
            title: item.title,
            subtitle: item.subtitle,
            artUrl: item.artUrl,
            length: _length,
          );
  }

  /// `PropertiesChanged` del Player con le sole proprietà [names].
  Future<void> _emit(List<String> names) async {
    if (_disposed) return;
    final all = mprisPlayerProperties(_state, position: _currentPosition);
    try {
      await _object?.emitPropertiesChanged(mprisPlayerInterface,
          changedProperties: {for (final name in names) name: all[name]!});
    } on Object catch (e) {
      // Il pannello è accessorio: un suo errore non deve fermare il player.
      _log.warning('pannello media: $e');
    }
  }

  Future<void> _emitSeeked(Duration position) async {
    if (_disposed) return;
    try {
      await _object?.emitSignal(mprisPlayerInterface, 'Seeked',
          [DBusInt64(position.inMicroseconds)]);
    } on Object catch (e) {
      _log.warning('pannello media: $e');
    }
  }

  void _press(String method) {
    final button = mprisButton(method,
        status: _status, canGoNext: _canGoNext, canGoPrevious: _canGoPrevious);
    if (button != null && !_buttons.isClosed) _buttons.add(button);
  }

  @override
  bool get handlesMediaKeys => true;

  @override
  Future<void> setMetadata(
      {required String title, String? subtitle, String? thumbnailUrl}) {
    _track++;
    _item = (title: title, subtitle: subtitle, artUrl: thumbnailUrl);
    // Nuovo elemento: la durata arriva con il prossimo [setTimeline].
    _length = null;
    _setPosition(Duration.zero);
    _rebuildMetadata();
    return _emit(const ['Metadata']);
  }

  @override
  Future<void> setPlaying(bool playing) async {
    final status =
        playing ? MprisPlaybackStatus.playing : MprisPlaybackStatus.paused;
    if (status == _status) return;
    // La posizione smette (o riprende) di avanzare da adesso.
    _setPosition(_currentPosition);
    _status = status;
    await _emit(const ['PlaybackStatus']);
  }

  /// La posizione non si emette: lo spec vuole che i client la chiedano e
  /// la facciano avanzare da soli. Se però si discosta da quella prevista di
  /// più di [_seekThreshold] (salto, ripresa, watch party) si manda
  /// `Seeked`, così il widget non resta indietro. La durata va nei metadati,
  /// quando cambia.
  @override
  Future<void> setTimeline(
      {required Duration position, required Duration duration}) async {
    final jump = (position - _currentPosition).abs() > _seekThreshold;
    _setPosition(position);
    if (_item == null) return;
    if (jump) await _emitSeeked(position);
    if (duration <= Duration.zero || duration == _length) return;
    _length = duration;
    _rebuildMetadata();
    await _emit(const ['Metadata']);
  }

  @override
  Future<void> setNextEnabled(bool enabled) async {
    if (enabled == _canGoNext) return;
    _canGoNext = enabled;
    await _emit(const ['CanGoNext']);
  }

  @override
  Future<void> setPreviousEnabled(bool enabled) async {
    if (enabled == _canGoPrevious) return;
    _canGoPrevious = enabled;
    await _emit(const ['CanGoPrevious']);
  }

  /// MPRIS non mostra il watch party.
  @override
  Future<void> setParty(int? members) async {}

  /// Broadcast: durante il passaggio all'episodio successivo ascoltano due
  /// schermate.
  @override
  Stream<MediaButton> get buttons => _buttons.stream;

  @override
  Future<void> clear() {
    _status = MprisPlaybackStatus.stopped;
    _item = null;
    _length = null;
    _canGoNext = false;
    _canGoPrevious = false;
    _setPosition(Duration.zero);
    _rebuildMetadata();
    return _emit(
        const ['PlaybackStatus', 'Metadata', 'CanGoNext', 'CanGoPrevious']);
  }

  /// Libera il nome e chiude il client: il pannello sparisce.
  @override
  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    try {
      await _client.releaseName(mprisBusName).timeout(_timeout);
    } on Object catch (e) {
      _log.fine('rilascio del nome: $e');
    }
    await _close(_client);
    await _buttons.close();
  }
}

/// L'oggetto `/org/mpris/MediaPlayer2` con le due interfacce MPRIS.
class _MprisObject extends DBusObject {
  _MprisObject(this._session, this._raise)
      : super(DBusObjectPath(mprisObjectPath)) {
    _session._object = this;
  }

  final MprisMediaSession _session;
  final Future<void> Function() _raise;

  static const _buttonMethods = {
    'Next',
    'Previous',
    'Pause',
    'PlayPause',
    'Stop',
    'Play',
  };

  Map<String, DBusValue>? _properties(String interface) => switch (interface) {
        mprisRootInterface => mprisRootProperties(),
        mprisPlayerInterface => mprisPlayerProperties(_session._state,
            position: _session._currentPosition),
        _ => null,
      };

  @override
  List<DBusIntrospectInterface> introspect() => mprisIntrospection();

  @override
  Future<DBusMethodResponse> handleMethodCall(DBusMethodCall call) async {
    switch (call.interface) {
      case mprisRootInterface:
        switch (call.name) {
          case 'Raise':
            try {
              await _raise();
            } on Object catch (e) {
              _log.warning('Raise: $e');
            }
            return DBusMethodSuccessResponse();
          // CanQuit è false: lo spec vuole che Quit non faccia niente.
          case 'Quit':
            return DBusMethodSuccessResponse();
        }
      case mprisPlayerInterface:
        if (_buttonMethods.contains(call.name)) {
          _session._press(call.name);
          return DBusMethodSuccessResponse();
        }
        switch (call.name) {
          // CanSeek è false: lo spec vuole che non facciano niente.
          case 'Seek' || 'SetPosition':
            return DBusMethodSuccessResponse();
          case 'OpenUri':
            return DBusMethodErrorResponse.notSupported();
        }
      default:
        return DBusMethodErrorResponse.unknownInterface();
    }
    return DBusMethodErrorResponse.unknownMethod();
  }

  @override
  Future<DBusMethodResponse> getProperty(String interface, String name) async {
    final properties = _properties(interface);
    if (properties == null) return DBusMethodErrorResponse.unknownInterface();
    final value = properties[name];
    return value == null
        ? DBusMethodErrorResponse.unknownProperty()
        : DBusGetPropertyResponse(value);
  }

  @override
  Future<DBusMethodResponse> setProperty(
      String interface, String name, DBusValue value) async {
    final properties = _properties(interface);
    if (properties == null) return DBusMethodErrorResponse.unknownInterface();
    return properties.containsKey(name)
        ? DBusMethodErrorResponse.propertyReadOnly()
        : DBusMethodErrorResponse.unknownProperty();
  }

  @override
  Future<DBusMethodResponse> getAllProperties(String interface) async {
    final properties = _properties(interface);
    return properties == null
        ? DBusMethodErrorResponse.unknownInterface()
        : DBusGetAllPropertiesResponse(properties);
  }
}
