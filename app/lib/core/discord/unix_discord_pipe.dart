import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';

import 'discord_ipc.dart';

/// Percorsi dei socket di Discord, nell'ordine in cui provarli (spec §6.3):
/// la cartella base (`$XDG_RUNTIME_DIR`, altrimenti `$TMPDIR`, `$TMP`,
/// `$TEMP`, `/tmp`), poi quella del Flatpak e quella dello Snap, ognuna con
/// `discord-ipc-0..9`. Le variabili vuote contano come assenti.
List<String> discordSocketPaths(Map<String, String> env) {
  final base = [
    env['XDG_RUNTIME_DIR'],
    env['TMPDIR'],
    env['TMP'],
    env['TEMP'],
  ].firstWhere((v) => v != null && v.isNotEmpty, orElse: () => '/tmp')!;
  // Senza barre finali, così i percorsi non contengono `//`.
  final root = base.replaceFirst(RegExp(r'/+$'), '');
  return [
    for (final dir in [
      root,
      '$root/app/com.discordapp.Discord',
      '$root/snap.discord',
    ])
      for (var i = 0; i < 10; i++) '$dir/discord-ipc-$i',
  ];
}

// La libreria si apre al primo uso: su Windows questo file si importa ma non
// si usa mai.
final _libc = DynamicLibrary.open('libc.so.6');

// `isLeaf`: chiamate brevi che non tornano mai in Dart. Senza il passaggio
// dalla VM tra la chiamata e la lettura di errno, la VM non ha occasione di
// cambiare errno nel frattempo. `connect` no: su un socket Unix può bloccare
// (coda di Discord piena), e una chiamata leaf ferma anche la VM; il suo
// errno non si legge.
final _socket = _libc.lookupFunction<Int32 Function(Int32, Int32, Int32),
    int Function(int, int, int)>('socket', isLeaf: true);

final _connect = _libc.lookupFunction<
    Int32 Function(Int32, Pointer<Uint8>, Uint32),
    int Function(int, Pointer<Uint8>, int)>('connect');

final _send = _libc.lookupFunction<
    IntPtr Function(Int32, Pointer<Uint8>, Size, Int32),
    int Function(int, Pointer<Uint8>, int, int)>('send', isLeaf: true);

final _recv = _libc.lookupFunction<
    IntPtr Function(Int32, Pointer<Uint8>, Size, Int32),
    int Function(int, Pointer<Uint8>, int, int)>('recv', isLeaf: true);

final _close = _libc.lookupFunction<Int32 Function(Int32), int Function(int)>(
    'close',
    isLeaf: true);

final _errnoLocation = _libc.lookupFunction<Pointer<Int32> Function(),
    Pointer<Int32> Function()>('__errno_location', isLeaf: true);

int get _errno => _errnoLocation().value;

const _afUnix = 1;
const _sockStream = 1;
// Il descrittore non passa ai processi figli (mpv, xdg-open, l'installer).
const _sockCloexec = 0x80000;
const _msgDontWait = 0x40;
// Se Discord chiude il socket, `send` dà EPIPE invece di un SIGPIPE che
// chiuderebbe l'app.
const _msgNoSignal = 0x4000;
const _eintr = 4;
const _eagain = 11;

/// `sockaddr_un` su Linux: `sun_family` (u16) più `sun_path` (108 byte, con
/// lo zero finale).
const _sockaddrUnSize = 110;
const _sunPathMax = 107;
const _readChunk = 64 * 1024;

/// [DiscordPipe] sul socket Unix `discord-ipc-N` di Discord per Linux. Le
/// chiamate a libc sono sincrone; [read] e [write] usano `MSG_DONTWAIT` e
/// quindi non bloccano, come la pipe di Windows: un Discord bloccato che non
/// legge più non ferma il thread dell'interfaccia.
class UnixDiscordPipe implements DiscordPipe {
  UnixDiscordPipe({Map<String, String>? env})
      : _env = env ?? Platform.environment;

  final Map<String, String> _env;
  int? _fd;

  @override
  bool open() {
    close();
    for (final path in discordSocketPaths(_env)) {
      final fd = _tryConnect(path);
      if (fd != null) {
        _fd = fd;
        return true;
      }
    }
    return false;
  }

  /// Il descrittore connesso a [path], o `null` se lì Discord non c'è.
  static int? _tryConnect(String path) {
    final pathBytes = utf8.encode(path);
    if (pathBytes.length > _sunPathMax) return null;
    final fd = _socket(_afUnix, _sockStream | _sockCloexec, 0);
    if (fd < 0) return null;
    final address = calloc<Uint8>(_sockaddrUnSize);
    try {
      address.cast<Uint16>().value = _afUnix;
      (address + 2).asTypedList(pathBytes.length).setAll(0, pathBytes);
      if (_connect(fd, address, _sockaddrUnSize) == 0) return fd;
    } finally {
      calloc.free(address);
    }
    _close(fd);
    return null;
  }

  int _requireFd() =>
      _fd ?? (throw const DiscordPipeException('socket non aperto'));

  @override
  void write(Uint8List bytes) {
    final fd = _requireFd();
    if (bytes.isEmpty) return;
    final buffer = malloc<Uint8>(bytes.length);
    try {
      buffer.asTypedList(bytes.length).setAll(0, bytes);
      var sent = 0;
      while (sent < bytes.length) {
        final n = _send(fd, buffer + sent, bytes.length - sent,
            _msgNoSignal | _msgDontWait);
        if (n < 0) {
          final errno = _errno;
          if (errno == _eintr) continue;
          // Buffer del socket pieno: Discord non legge. Aspettare
          // bloccherebbe l'app; il messaggio è già a metà, quindi si lascia
          // cadere la connessione e il client la riapre.
          if (errno == _eagain) {
            throw const DiscordPipeException(
                'Discord non legge: buffer del socket pieno');
          }
          throw DiscordPipeException('scrittura non riuscita (errno $errno)');
        }
        sent += n;
      }
    } finally {
      malloc.free(buffer);
    }
  }

  @override
  Uint8List read() {
    final fd = _requireFd();
    final buffer = malloc<Uint8>(_readChunk);
    try {
      while (true) {
        final n = _recv(fd, buffer, _readChunk, _msgDontWait);
        if (n > 0) return Uint8List.fromList(buffer.asTypedList(n));
        if (n == 0) throw const DiscordPipeException('socket chiuso');
        final errno = _errno;
        if (errno == _eintr) continue;
        // EAGAIN (uguale a EWOULDBLOCK su Linux): nessun byte arrivato.
        if (errno == _eagain) return Uint8List(0);
        throw DiscordPipeException('lettura non riuscita (errno $errno)');
      }
    } finally {
      malloc.free(buffer);
    }
  }

  @override
  void close() {
    final fd = _fd;
    _fd = null;
    if (fd != null) _close(fd);
  }
}
