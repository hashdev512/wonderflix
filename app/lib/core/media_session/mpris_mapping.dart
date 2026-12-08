import 'package:dbus/dbus.dart';

import 'media_session.dart';

// Logica pura di MPRIS (spec §6.1): stato, metadati e proprietà nei tipi
// D-Bus dello spec (https://specifications.freedesktop.org/mpris-spec/).
// Plasma ignora in silenzio i valori col tipo sbagliato: i test controllano
// ogni proprietà contro l'introspezione.

const mprisBusName = 'org.mpris.MediaPlayer2.wonderflix';
const mprisObjectPath = '/org/mpris/MediaPlayer2';
const mprisRootInterface = 'org.mpris.MediaPlayer2';
const mprisPlayerInterface = 'org.mpris.MediaPlayer2.Player';

/// `PlaybackStatus` di MPRIS.
enum MprisPlaybackStatus {
  playing('Playing'),
  paused('Paused'),
  stopped('Stopped');

  const MprisPlaybackStatus(this.dbusName);

  final String dbusName;
}

/// Lo stato del Player che si vede sul bus, salvo la posizione.
class MprisPlayerState {
  const MprisPlayerState({
    required this.status,
    required this.metadata,
    required this.canGoNext,
    required this.canGoPrevious,
  });

  final MprisPlaybackStatus status;
  final Map<String, DBusValue> metadata;
  final bool canGoNext;
  final bool canGoPrevious;
}

/// Il pulsante per un metodo di `org.mpris.MediaPlayer2.Player`, o `null`
/// se il metodo non ne ha (`Seek`, `SetPosition`, `OpenUri`) o è spento:
/// lo spec vuole che `Next` e `Previous` non facciano niente quando
/// `CanGoNext` e `CanGoPrevious` sono false.
MediaButton? mprisButton(
  String method, {
  required MprisPlaybackStatus status,
  required bool canGoNext,
  required bool canGoPrevious,
}) =>
    switch (method) {
      'Play' => MediaButton.play,
      'Pause' => MediaButton.pause,
      'PlayPause' => status == MprisPlaybackStatus.playing
          ? MediaButton.pause
          : MediaButton.play,
      'Stop' => MediaButton.stop,
      'Next' => canGoNext ? MediaButton.next : null,
      'Previous' => canGoPrevious ? MediaButton.previous : null,
      _ => null,
    };

/// Tempo MPRIS: microsecondi in un `x` (int64).
DBusInt64 mprisTime(Duration time) => DBusInt64(time.inMicroseconds);

/// `Metadata` per l'elemento numero [track]: ogni elemento ha un trackid
/// suo. [subtitle] vuoto → niente `xesam:artist`; [artUrl] vuoto → niente
/// `mpris:artUrl`; [length] assente o zero → niente `mpris:length`.
Map<String, DBusValue> mprisMetadata({
  required int track,
  required String title,
  String? subtitle,
  String? artUrl,
  Duration? length,
}) {
  final artist = subtitle?.trim() ?? '';
  return {
    'mpris:trackid': DBusObjectPath('/it/wonderflix/track/$track'),
    'xesam:title': DBusString(title),
    if (artist.isNotEmpty) 'xesam:artist': DBusArray.string([artist]),
    if (artUrl != null && artUrl.isNotEmpty) 'mpris:artUrl': DBusString(artUrl),
    if (length != null && length > Duration.zero)
      'mpris:length': mprisTime(length),
  };
}

/// Posizione attuale: [reported] è l'ultima data dal player, [elapsed] il
/// tempo passato da allora. Il player la manda ogni pochi secondi, ma i
/// client MPRIS la leggono quando vogliono.
Duration mprisPosition({
  required Duration reported,
  required Duration elapsed,
  required bool playing,
  Duration? length,
}) {
  if (!playing) return reported;
  final position = reported + elapsed;
  return length != null && length > Duration.zero && position > length
      ? length
      : position;
}

/// Proprietà di `org.mpris.MediaPlayer2`.
Map<String, DBusValue> mprisRootProperties() => {
      'CanQuit': const DBusBoolean(false),
      'CanRaise': const DBusBoolean(true),
      'HasTrackList': const DBusBoolean(false),
      'Identity': const DBusString('WonderFlix'),
      'DesktopEntry': const DBusString('it.wonderflix.WonderFlix'),
      'SupportedUriSchemes': DBusArray.string(const []),
      'SupportedMimeTypes': DBusArray.string(const []),
    };

/// Proprietà di `org.mpris.MediaPlayer2.Player`. `CanSeek` è false perché
/// [MediaButton] non ha il salto; `Rate` è fisso a 1.
Map<String, DBusValue> mprisPlayerProperties(
  MprisPlayerState state, {
  required Duration position,
}) =>
    {
      'PlaybackStatus': DBusString(state.status.dbusName),
      'Rate': const DBusDouble(1),
      'MinimumRate': const DBusDouble(1),
      'MaximumRate': const DBusDouble(1),
      'Metadata': DBusDict.stringVariant(state.metadata),
      'Position': mprisTime(position),
      'CanGoNext': DBusBoolean(state.canGoNext),
      'CanGoPrevious': DBusBoolean(state.canGoPrevious),
      'CanPlay': const DBusBoolean(true),
      'CanPause': const DBusBoolean(true),
      'CanSeek': const DBusBoolean(false),
      'CanControl': const DBusBoolean(true),
    };

/// Introspezione delle due interfacce, per `busctl`, `qdbus` e Plasma.
List<DBusIntrospectInterface> mprisIntrospection() {
  DBusIntrospectProperty read(String name, String type) =>
      DBusIntrospectProperty(name, DBusSignature(type),
          access: DBusPropertyAccess.read);
  DBusIntrospectArgument arg(String type, String name) =>
      DBusIntrospectArgument(DBusSignature(type), DBusArgumentDirection.in_,
          name: name);
  DBusIntrospectMethod method(String name,
          [List<DBusIntrospectArgument> args = const []]) =>
      DBusIntrospectMethod(name, args: args);

  return [
    DBusIntrospectInterface(
      mprisRootInterface,
      methods: [method('Raise'), method('Quit')],
      properties: [
        read('CanQuit', 'b'),
        read('CanRaise', 'b'),
        read('HasTrackList', 'b'),
        read('Identity', 's'),
        read('DesktopEntry', 's'),
        read('SupportedUriSchemes', 'as'),
        read('SupportedMimeTypes', 'as'),
      ],
    ),
    DBusIntrospectInterface(
      mprisPlayerInterface,
      methods: [
        method('Next'),
        method('Previous'),
        method('Pause'),
        method('PlayPause'),
        method('Stop'),
        method('Play'),
        method('Seek', [arg('x', 'Offset')]),
        method('SetPosition', [arg('o', 'TrackId'), arg('x', 'Position')]),
        method('OpenUri', [arg('s', 'Uri')]),
      ],
      signals: [
        DBusIntrospectSignal('Seeked', args: [
          DBusIntrospectArgument(
              DBusSignature('x'), DBusArgumentDirection.out,
              name: 'Position'),
        ]),
      ],
      properties: [
        read('PlaybackStatus', 's'),
        read('Rate', 'd'),
        read('MinimumRate', 'd'),
        read('MaximumRate', 'd'),
        read('Metadata', 'a{sv}'),
        // Lo spec: Position non va nei PropertiesChanged, i client la
        // chiedono quando serve.
        DBusIntrospectProperty('Position', DBusSignature('x'),
            access: DBusPropertyAccess.read,
            annotations: [
              DBusIntrospectAnnotation(
                  'org.freedesktop.DBus.Property.EmitsChangedSignal', 'false'),
            ]),
        read('CanGoNext', 'b'),
        read('CanGoPrevious', 'b'),
        read('CanPlay', 'b'),
        read('CanPause', 'b'),
        read('CanSeek', 'b'),
        read('CanControl', 'b'),
      ],
    ),
  ];
}
