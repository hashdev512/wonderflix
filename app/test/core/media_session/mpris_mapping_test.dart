import 'package:dbus/dbus.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:wonderflix/core/media_session/media_session.dart';
import 'package:wonderflix/core/media_session/mpris_mapping.dart';

void main() {
  group('mprisButton', () {
    MediaButton? button(String method,
            {MprisPlaybackStatus status = MprisPlaybackStatus.playing,
            bool canGoNext = true,
            bool canGoPrevious = true}) =>
        mprisButton(method,
            status: status, canGoNext: canGoNext, canGoPrevious: canGoPrevious);

    test('PlayPause dipende dallo stato attuale', () {
      expect(button('PlayPause', status: MprisPlaybackStatus.playing),
          MediaButton.pause);
      expect(button('PlayPause', status: MprisPlaybackStatus.paused),
          MediaButton.play);
      expect(button('PlayPause', status: MprisPlaybackStatus.stopped),
          MediaButton.play);
    });

    test('Play, Pause, Stop, Next e Previous', () {
      expect(button('Play', status: MprisPlaybackStatus.paused),
          MediaButton.play);
      // Play durante la riproduzione non cambia niente, ma si inoltra.
      expect(button('Play'), MediaButton.play);
      expect(button('Pause'), MediaButton.pause);
      expect(button('Stop'), MediaButton.stop);
      expect(button('Next'), MediaButton.next);
      expect(button('Previous'), MediaButton.previous);
    });

    test('Next e Previous spenti non fanno niente', () {
      expect(button('Next', canGoNext: false), isNull);
      expect(button('Previous', canGoPrevious: false), isNull);
    });

    test('metodi senza pulsante', () {
      expect(button('Seek'), isNull);
      expect(button('SetPosition'), isNull);
      expect(button('OpenUri'), isNull);
      expect(button('Boh'), isNull);
    });
  });

  test('nomi di PlaybackStatus', () {
    expect(MprisPlaybackStatus.playing.dbusName, 'Playing');
    expect(MprisPlaybackStatus.paused.dbusName, 'Paused');
    expect(MprisPlaybackStatus.stopped.dbusName, 'Stopped');
  });

  group('mprisMetadata', () {
    test('tipi D-Bus dello spec MPRIS', () {
      final metadata = mprisMetadata(
        track: 7,
        title: 'Il trono di spade',
        subtitle: 'S1 E3 · Lord Snow',
        artUrl: 'https://example.org/Items/1/Images/Primary',
        length: const Duration(minutes: 58, milliseconds: 250),
      );

      final trackId = metadata['mpris:trackid'];
      expect(trackId, isA<DBusObjectPath>());
      expect((trackId! as DBusObjectPath).value, '/it/wonderflix/track/7');
      expect(metadata['mpris:length'], isA<DBusInt64>());
      expect((metadata['mpris:length']! as DBusInt64).value,
          const Duration(minutes: 58, milliseconds: 250).inMicroseconds);
      expect(metadata['xesam:title'], isA<DBusString>());
      expect(metadata['xesam:title'], isNot(isA<DBusObjectPath>()));
      expect(metadata['xesam:title']!.asString(), 'Il trono di spade');
      final artist = metadata['xesam:artist'];
      expect(artist, isA<DBusArray>());
      expect(artist!.signature, DBusSignature('as'));
      expect(artist.asStringArray(), ['S1 E3 · Lord Snow']);
      expect(metadata['mpris:artUrl'], isA<DBusString>());
      expect(metadata['mpris:artUrl']!.asString(),
          'https://example.org/Items/1/Images/Primary');
      // Tutta la mappa diventa un a{sv}.
      expect(DBusDict.stringVariant(metadata).signature,
          DBusSignature('a{sv}'));
    });

    test('un trackid diverso per ogni elemento', () {
      String id(int track) =>
          (mprisMetadata(track: track, title: 'x')['mpris:trackid']!
                  as DBusObjectPath)
              .value;
      expect(id(1), isNot(id(2)));
    });

    test('senza immagine, sottotitolo né durata', () {
      final metadata = mprisMetadata(
          track: 1, title: 'Heat', subtitle: '', artUrl: '', length: null);
      expect(metadata.keys,
          unorderedEquals(['mpris:trackid', 'xesam:title']));
      expect(
          mprisMetadata(track: 1, title: 'Heat', subtitle: '  ')
              .containsKey('xesam:artist'),
          isFalse);
      expect(
          mprisMetadata(track: 1, title: 'Heat', length: Duration.zero)
              .containsKey('mpris:length'),
          isFalse);
    });
  });

  test('posizione in microsecondi', () {
    final position = mprisTime(const Duration(minutes: 1, milliseconds: 5));
    expect(position, isA<DBusInt64>());
    expect(position.value, 60005000);
  });

  group('mprisPosition', () {
    test('in riproduzione avanza col tempo passato', () {
      expect(
          mprisPosition(
              reported: const Duration(seconds: 10),
              elapsed: const Duration(seconds: 3),
              playing: true),
          const Duration(seconds: 13));
    });

    test('in pausa resta ferma', () {
      expect(
          mprisPosition(
              reported: const Duration(seconds: 10),
              elapsed: const Duration(seconds: 3),
              playing: false),
          const Duration(seconds: 10));
    });

    test('non supera la durata', () {
      expect(
          mprisPosition(
              reported: const Duration(seconds: 58),
              elapsed: const Duration(seconds: 5),
              playing: true,
              length: const Duration(minutes: 1)),
          const Duration(minutes: 1));
    });
  });

  group('proprietà', () {
    test('org.mpris.MediaPlayer2', () {
      final props = mprisRootProperties();
      expect(props['Identity'], DBusString('WonderFlix'));
      expect(props['DesktopEntry'], DBusString('it.wonderflix.WonderFlix'));
      expect(props['CanRaise'], const DBusBoolean(true));
      expect(props['CanQuit'], const DBusBoolean(false));
      expect(props['HasTrackList'], const DBusBoolean(false));
      expect(props['SupportedUriSchemes']!.signature, DBusSignature('as'));
      expect(props['SupportedMimeTypes']!.signature, DBusSignature('as'));
    });

    test('org.mpris.MediaPlayer2.Player', () {
      final props = mprisPlayerProperties(
        const MprisPlayerState(
          status: MprisPlaybackStatus.paused,
          metadata: {},
          canGoNext: true,
          canGoPrevious: false,
        ),
        position: const Duration(seconds: 2),
      );
      expect(props['PlaybackStatus'], DBusString('Paused'));
      expect(props['Position'], const DBusInt64(2000000));
      expect(props['Metadata']!.signature, DBusSignature('a{sv}'));
      expect(props['CanGoNext'], const DBusBoolean(true));
      expect(props['CanGoPrevious'], const DBusBoolean(false));
      expect(props['CanPlay'], const DBusBoolean(true));
      expect(props['CanPause'], const DBusBoolean(true));
      expect(props['CanControl'], const DBusBoolean(true));
      expect(props['CanSeek'], const DBusBoolean(false));
      expect(props['Rate'], const DBusDouble(1));
    });

    test('ogni proprietà ha il tipo dichiarato nell\'introspezione', () {
      final values = {
        mprisRootInterface: mprisRootProperties(),
        mprisPlayerInterface: mprisPlayerProperties(
            MprisPlayerState(
              status: MprisPlaybackStatus.playing,
              metadata: mprisMetadata(track: 1, title: 'Heat'),
              canGoNext: false,
              canGoPrevious: false,
            ),
            position: Duration.zero),
      };
      final interfaces = mprisIntrospection();
      expect(interfaces.map((i) => i.name),
          unorderedEquals([mprisRootInterface, mprisPlayerInterface]));
      for (final interface in interfaces) {
        final props = values[interface.name]!;
        expect(interface.properties.map((p) => p.name),
            unorderedEquals(props.keys),
            reason: interface.name);
        for (final property in interface.properties) {
          expect(props[property.name]!.signature, property.type,
              reason: '${interface.name}.${property.name}');
        }
      }
    });

    test('l\'introspezione dichiara i metodi dello spec', () {
      final byName = {for (final i in mprisIntrospection()) i.name: i};
      expect(byName[mprisRootInterface]!.methods.map((m) => m.name),
          unorderedEquals(['Raise', 'Quit']));
      expect(
          byName[mprisPlayerInterface]!.methods.map((m) => m.name),
          unorderedEquals([
            'Next',
            'Previous',
            'Pause',
            'PlayPause',
            'Stop',
            'Play',
            'Seek',
            'SetPosition',
            'OpenUri',
          ]));
      expect(byName[mprisPlayerInterface]!.signals.map((s) => s.name),
          ['Seeked']);
    });
  });
}
