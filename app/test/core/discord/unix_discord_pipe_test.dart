// Prova il socket vero: un server Unix nella cartella temporanea fa da
// Discord. Solo su Linux (la CI gira su Windows).
@TestOn('linux')
library;

import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:wonderflix/core/discord/discord_ipc.dart';
import 'package:wonderflix/core/discord/unix_discord_pipe.dart';

void main() {
  late Directory dir;
  ServerSocket? server;
  late UnixDiscordPipe pipe;

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('wf_discord');
    pipe = UnixDiscordPipe(env: {'XDG_RUNTIME_DIR': dir.path});
  });

  tearDown(() async {
    pipe.close();
    await server?.close();
    server = null;
    await dir.delete(recursive: true);
  });

  Future<Socket> listenAndOpen(String name) async {
    server = await ServerSocket.bind(
        InternetAddress('${dir.path}/$name', type: InternetAddressType.unix),
        0);
    final accepted = server!.first;
    expect(pipe.open(), isTrue);
    return accepted;
  }

  /// Aspetta byte da [pipe] lasciando girare il server.
  Future<Uint8List> readSome() async {
    for (var i = 0; i < 100; i++) {
      final bytes = pipe.read();
      if (bytes.isNotEmpty) return bytes;
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    fail('nessun byte da leggere');
  }

  test('senza socket open restituisce false', () {
    expect(pipe.open(), isFalse);
    expect(() => pipe.read(), throwsA(isA<DiscordPipeException>()));
  });

  test('percorsi troppo lunghi per sockaddr_un si saltano', () {
    final long = UnixDiscordPipe(env: {'XDG_RUNTIME_DIR': '/${'x' * 120}'});
    expect(long.open(), isFalse);
  });

  test('si connette, scrive, legge e chiude', () async {
    final client = await listenAndOpen('discord-ipc-3');
    final received = <int>[];
    final done = Completer<void>();
    client.listen((data) {
      received.addAll(data);
      if (received.length >= 5) done.complete();
    });

    expect(pipe.read(), isEmpty);
    pipe.write(Uint8List.fromList([1, 2, 3, 4, 5]));
    await done.future.timeout(const Duration(seconds: 2));
    expect(received, [1, 2, 3, 4, 5]);

    client.add([9, 8, 7]);
    await client.flush();
    expect(await readSome(), [9, 8, 7]);

    pipe.close();
    pipe.close();
    expect(() => pipe.write(Uint8List(1)),
        throwsA(isA<DiscordPipeException>()));
    await client.close();
  });

  test('Discord bloccato che non legge: write lancia invece di bloccare l\'app',
      () async {
    // Il server accetta ma non legge mai: il buffer del socket si riempie.
    server = await ServerSocket.bind(
        InternetAddress('${dir.path}/discord-ipc-0',
            type: InternetAddressType.unix),
        0);
    final accepted = Completer<Socket>();
    final sub = server!.listen(accepted.complete);
    addTearDown(sub.cancel);
    expect(pipe.open(), isTrue);
    // Nessuno ascolta il socket accettato: Dart non ne legge niente.
    final client = await accepted.future;
    addTearDown(client.destroy);

    // Molto più del buffer di un socket Unix (qualche centinaio di KB). Senza
    // MSG_DONTWAIT send resterebbe ferma qui per sempre.
    final big = Uint8List(32 * 1024 * 1024);
    expect(() => pipe.write(big), throwsA(isA<DiscordPipeException>()));
  });

  test('il Flatpak si trova nella sua sottocartella', () async {
    await Directory('${dir.path}/app/com.discordapp.Discord')
        .create(recursive: true);
    final client =
        await listenAndOpen('app/com.discordapp.Discord/discord-ipc-0');
    client.destroy();
  });

  test('se Discord chiude, read e write lanciano', () async {
    final client = await listenAndOpen('discord-ipc-0');
    client.destroy();
    var closed = false;
    for (var i = 0; i < 100 && !closed; i++) {
      try {
        pipe.read();
        await Future<void>.delayed(const Duration(milliseconds: 10));
      } on DiscordPipeException {
        closed = true;
      }
    }
    expect(closed, isTrue);
    // Niente SIGPIPE: l'errore arriva come eccezione.
    expect(() => pipe.write(Uint8List.fromList([1, 2, 3])),
        throwsA(isA<DiscordPipeException>()));
  });
}
