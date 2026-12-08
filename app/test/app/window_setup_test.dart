import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:wonderflix/app/window_setup.dart';

void main() {
  test('codifica e decodifica i bordi della finestra', () {
    const rect = Rect.fromLTWH(10, 20, 1280, 800);
    expect(parseBounds(encodeBounds(rect)), rect);
  });

  test('valori non validi o troppo piccoli vengono ignorati', () {
    expect(parseBounds(null), isNull);
    expect(parseBounds('a,b,c,d'), isNull);
    expect(parseBounds('0,0,100,100'), isNull);
  });

  group('isVisibleOnAnyDisplay', () {
    const display = Rect.fromLTWH(0, 0, 1920, 1080);

    test('finestra interamente dentro un display', () {
      expect(
        isVisibleOnAnyDisplay(
            const Rect.fromLTWH(100, 100, 800, 600), [display]),
        isTrue,
      );
    });

    test('finestra parzialmente dentro, con almeno 100x100 px visibili', () {
      expect(
        isVisibleOnAnyDisplay(
            const Rect.fromLTWH(1800, 100, 800, 600), [display]),
        isTrue,
      );
    });

    test('finestra completamente fuori da ogni display', () {
      expect(
        isVisibleOnAnyDisplay(
            const Rect.fromLTWH(3000, 3000, 800, 600), [display]),
        isFalse,
      );
    });

    test('solo una sottile fetta visibile: non basta', () {
      expect(
        isVisibleOnAnyDisplay(
            const Rect.fromLTWH(1910, 100, 800, 600), [display]),
        isFalse,
      );
    });
  });

  test('la posizione si salva solo per la finestra normale', () {
    expect(
        shouldSaveBounds(minimized: false, maximized: false, fullScreen: false),
        isTrue);
    expect(
        shouldSaveBounds(minimized: true, maximized: false, fullScreen: false),
        isFalse);
    expect(
        shouldSaveBounds(minimized: false, maximized: true, fullScreen: false),
        isFalse);
    expect(
        shouldSaveBounds(minimized: false, maximized: false, fullScreen: true),
        isFalse);
  });

  group('boundsToRestore', () {
    const display = Rect.fromLTWH(0, 0, 1920, 1080);
    const saved = Rect.fromLTWH(100, 120, 1280, 800);

    test('niente di salvato: si resta su dimensione e centro di default', () {
      expect(boundsToRestore(null, const [display], wayland: false), isNull);
      expect(boundsToRestore(null, const [], wayland: true), isNull);
    });

    test('X11 e Windows: posizione e dimensione, se visibile', () {
      expect(boundsToRestore(saved, const [display], wayland: false),
          const RestoreBounds(saved));
    });

    test('X11 e Windows: fuori da ogni display non si rimette niente', () {
      expect(
          boundsToRestore(const Rect.fromLTWH(3000, 3000, 1280, 800),
              const [display],
              wayland: false),
          isNull);
    });

    test('Wayland: solo la dimensione, la posizione la sceglie il compositor',
        () {
      expect(boundsToRestore(saved, const [], wayland: true),
          const RestoreSize(Size(1280, 800)));
      // La posizione salvata non conta, nemmeno fuori dai display.
      expect(
          boundsToRestore(const Rect.fromLTWH(3000, 3000, 1280, 800),
              const [display],
              wayland: true),
          const RestoreSize(Size(1280, 800)));
    });
  });

  test('isWaylandSession legge XDG_SESSION_TYPE', () {
    expect(isWaylandSession(const {'XDG_SESSION_TYPE': 'wayland'}), isTrue);
    expect(isWaylandSession(const {'XDG_SESSION_TYPE': 'x11'}), isFalse);
    expect(isWaylandSession(const {}), isFalse);
  });
}
