import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'platform_info.dart';

/// Il sistema su cui gira l'app. La logica sceglie da qui, non da
/// `Platform.isLinux`: così i test girano uguali su Windows (CI) e Linux.
enum HostPlatform {
  windows,
  linux,
  android,
  androidTv,
  web;

  bool get isAndroid =>
      this == HostPlatform.android || this == HostPlatform.androidTv;

  bool get isDesktop =>
      this == HostPlatform.windows || this == HostPlatform.linux;
}

/// Il sistema di questa app. Nei widget test `pumpApp` lo fissa a Windows.
final hostPlatformProvider =
    Provider<HostPlatform>((ref) => currentHostPlatform());

/// Riga del sistema per il log di avvio e la diagnostica su Linux (spec
/// §6.6), es. "CachyOS · KDE · wayland · 7.3.8-1-cachyos". [osRelease] è il
/// testo di `/etc/os-release`, [kernel] la versione del kernel. I pezzi
/// mancanti si saltano.
String linuxSystemLine({
  required String osRelease,
  required Map<String, String> env,
  required String kernel,
}) {
  final fields = _parseOsRelease(osRelease);
  String? nonEmpty(String? value) =>
      value == null || value.trim().isEmpty ? null : value.trim();
  final name =
      nonEmpty(fields['PRETTY_NAME']) ?? nonEmpty(fields['NAME']) ?? 'Linux';
  return [
    name,
    nonEmpty(env['XDG_CURRENT_DESKTOP']),
    nonEmpty(env['XDG_SESSION_TYPE']),
    nonEmpty(kernel),
  ].nonNulls.join(' · ');
}

/// `CHIAVE=valore` per riga, con virgolette (doppie o singole) facoltative e
/// `\` davanti ai caratteri speciali (os-release(5)).
Map<String, String> _parseOsRelease(String text) {
  final fields = <String, String>{};
  for (final raw in text.split('\n')) {
    final line = raw.trim();
    if (line.isEmpty || line.startsWith('#')) continue;
    final eq = line.indexOf('=');
    if (eq <= 0) continue;
    var value = line.substring(eq + 1);
    if (value.length >= 2 &&
        (value.startsWith('"') && value.endsWith('"') ||
            value.startsWith("'") && value.endsWith("'"))) {
      value = value.substring(1, value.length - 1);
    }
    fields[line.substring(0, eq)] =
        value.replaceAllMapped(RegExp(r'\\(.)'), (m) => m[1]!);
  }
  return fields;
}
