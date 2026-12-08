import 'package:flutter_test/flutter_test.dart';
import 'package:wonderflix/core/discord/unix_discord_pipe.dart';

List<String> _socketsIn(String dir) =>
    [for (var i = 0; i < 10; i++) '$dir/discord-ipc-$i'];

void main() {
  test('con XDG_RUNTIME_DIR: cartella base, poi Flatpak, poi Snap', () {
    final paths = discordSocketPaths({
      'XDG_RUNTIME_DIR': '/run/user/1000',
      'TMPDIR': '/var/tmp',
    });
    expect(paths, [
      ..._socketsIn('/run/user/1000'),
      ..._socketsIn('/run/user/1000/app/com.discordapp.Discord'),
      ..._socketsIn('/run/user/1000/snap.discord'),
    ]);
  });

  test('senza XDG_RUNTIME_DIR si usa TMPDIR', () {
    final paths = discordSocketPaths({'TMPDIR': '/var/tmp', 'TMP': '/x'});
    expect(paths, hasLength(30));
    expect(paths.first, '/var/tmp/discord-ipc-0');
    expect(paths[10], '/var/tmp/app/com.discordapp.Discord/discord-ipc-0');
    expect(paths.last, '/var/tmp/snap.discord/discord-ipc-9');
  });

  test('poi TMP e TEMP, nell\'ordine', () {
    expect(discordSocketPaths({'TMP': '/a', 'TEMP': '/b'}).first,
        '/a/discord-ipc-0');
    expect(discordSocketPaths({'TEMP': '/b'}).first, '/b/discord-ipc-0');
  });

  test('senza variabili si usa /tmp', () {
    final paths = discordSocketPaths(const {});
    expect(paths, [
      ..._socketsIn('/tmp'),
      ..._socketsIn('/tmp/app/com.discordapp.Discord'),
      ..._socketsIn('/tmp/snap.discord'),
    ]);
  });

  test('una variabile vuota conta come assente', () {
    final paths =
        discordSocketPaths({'XDG_RUNTIME_DIR': '', 'TMPDIR': '/var/tmp'});
    expect(paths.first, '/var/tmp/discord-ipc-0');
  });

  test('la barra finale non produce //', () {
    final paths = discordSocketPaths({'XDG_RUNTIME_DIR': '/run/user/1000/'});
    expect(paths.first, '/run/user/1000/discord-ipc-0');
    expect(
        paths[10], '/run/user/1000/app/com.discordapp.Discord/discord-ipc-0');
    expect(paths.where((p) => p.contains('//')), isEmpty);
  });
}
