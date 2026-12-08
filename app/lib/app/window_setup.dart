import 'dart:async';
import 'dart:ui';

import 'package:screen_retriever/screen_retriever.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:window_manager/window_manager.dart';

import '../core/platform/platform_info.dart';
import '../core/system/native_fullscreen.dart';

const _boundsKey = 'window_bounds';
const minWindowSize = Size(1024, 640);

String encodeBounds(Rect r) => '${r.left},${r.top},${r.width},${r.height}';

Rect? parseBounds(String? value) {
  final parts = value?.split(',').map(double.tryParse).toList();
  if (parts == null || parts.length != 4 || parts.contains(null)) return null;
  final rect = Rect.fromLTWH(parts[0]!, parts[1]!, parts[2]!, parts[3]!);
  if (rect.width < minWindowSize.width || rect.height < minWindowSize.height) {
    return null;
  }
  return rect;
}

/// `true` se il rettangolo [bounds] è visibile per almeno 100x100 px su
/// almeno uno dei [displays] (posizione salvata di un monitor non più
/// collegato, es. portatile scollegato dal docking).
bool isVisibleOnAnyDisplay(Rect bounds, List<Rect> displays) {
  for (final display in displays) {
    final intersection = bounds.intersect(display);
    if (intersection.width >= 100 && intersection.height >= 100) return true;
  }
  return false;
}

/// La posizione si ricorda solo per la finestra "normale": né ridotta a
/// icona, né massimizzata, né a schermo intero.
bool shouldSaveBounds({
  required bool minimized,
  required bool maximized,
  required bool fullScreen,
}) =>
    !minimized && !maximized && !fullScreen;

/// Cosa rimettere della finestra all'avvio (vedi [boundsToRestore]).
sealed class WindowRestore {
  const WindowRestore();
}

/// Posizione e dimensione (Windows, X11).
final class RestoreBounds extends WindowRestore {
  const RestoreBounds(this.bounds);

  final Rect bounds;

  @override
  bool operator ==(Object other) =>
      other is RestoreBounds && other.bounds == bounds;

  @override
  int get hashCode => bounds.hashCode;
}

/// Solo la dimensione (Wayland).
final class RestoreSize extends WindowRestore {
  const RestoreSize(this.size);

  final Size size;

  @override
  bool operator ==(Object other) => other is RestoreSize && other.size == size;

  @override
  int get hashCode => size.hashCode;
}

/// La sessione di Linux è Wayland ([env] è l'ambiente del processo).
bool isWaylandSession(Map<String, String> env) =>
    env['XDG_SESSION_TYPE'] == 'wayland';

/// Su Wayland la posizione la decide il compositor (spec §6.7 dell'app per
/// Linux): si rimette solo la dimensione salvata, e [displays] non serve.
/// Altrove posizione e dimensione, se [saved] si vede su uno dei
/// [displays]. `null`: dimensione e centro di default (`WindowOptions`).
WindowRestore? boundsToRestore(
  Rect? saved,
  List<Rect> displays, {
  required bool wayland,
}) {
  if (saved == null) return null;
  if (wayland) return RestoreSize(saved.size);
  return isVisibleOnAnyDisplay(saved, displays) ? RestoreBounds(saved) : null;
}

Future<List<Rect>> _currentDisplayRects() async {
  final displays = await screenRetriever.getAllDisplays();
  return displays
      .map((d) => (d.visiblePosition ?? Offset.zero) & (d.visibleSize ?? d.size))
      .toList();
}

/// Titolo, dimensione minima, posizione ricordata. La finestra viene mostrata
/// solo quando è pronta (niente lampo bianco all'avvio).
Future<void> setupWindow(SharedPreferences prefs) async {
  await windowManager.ensureInitialized();
  final saved = parseBounds(prefs.getString(_boundsKey));
  const options = WindowOptions(
    title: 'WonderFlix',
    size: Size(1440, 900),
    minimumSize: minWindowSize,
    center: true,
    backgroundColor: Color(0xFF0A0A0A),
  );
  // Su Wayland gli schermi non servono: la posizione non si usa.
  final wayland = isWaylandSession(environment());
  await windowManager.waitUntilReadyToShow(options, () async {
    final displays = saved == null || wayland
        ? const <Rect>[]
        : await _currentDisplayRects();
    switch (boundsToRestore(saved, displays, wayland: wayland)) {
      case RestoreBounds(:final bounds):
        await windowManager.setBounds(bounds);
      case RestoreSize(:final size):
        await windowManager.setSize(size);
      case null:
        break;
    }
    await windowManager.show();
    await windowManager.focus();
  });
  windowManager.addListener(_BoundsSaver(prefs));
}

class _BoundsSaver with WindowListener {
  _BoundsSaver(this._prefs);

  final SharedPreferences _prefs;

  Future<void> _save() async {
    // Lo schermo intero è nativo (`NativeFullScreen`): `window_manager` non
    // lo vede.
    final save = shouldSaveBounds(
      minimized: await windowManager.isMinimized(),
      maximized: await windowManager.isMaximized(),
      fullScreen: nativeFullScreen.active,
    );
    if (!save) return;
    await _prefs.setString(_boundsKey, encodeBounds(await windowManager.getBounds()));
  }

  @override
  void onWindowResized() => unawaited(_save());

  @override
  void onWindowMoved() => unawaited(_save());
}
