import 'dart:io';

import 'host_platform.dart';

/// Nome del PC.
String hostName() => Platform.localHostname;

Map<String, String> environment() => Platform.environment;

/// Versione del sistema, per il log di avvio e la diagnostica. Su Linux
/// `operatingSystemVersion` dà solo il kernel: si aggiungono distribuzione,
/// desktop e sessione (spec §6.6).
String systemDescription() => Platform.isLinux
    ? linuxSystemLine(
        osRelease: _readOrEmpty('/etc/os-release'),
        env: Platform.environment,
        kernel: _linuxKernel())
    : Platform.operatingSystemVersion;

/// Android TV / Fire TV: lì non ci sono finestra, libmpv né SMTC.
bool get isAndroidTv => Platform.isAndroid;

HostPlatform currentHostPlatform() => isAndroidTv
    ? HostPlatform.androidTv
    : Platform.isLinux
        ? HostPlatform.linux
        : HostPlatform.windows;

String _readOrEmpty(String path) {
  try {
    return File(path).readAsStringSync();
  } on Object {
    return '';
  }
}

/// Es. "7.3.8-1-cachyos". Se `/proc` non si legge, il secondo pezzo di
/// `operatingSystemVersion` ("Linux 7.3.8-1-cachyos #1 SMP ...").
String _linuxKernel() {
  final release = _readOrEmpty('/proc/sys/kernel/osrelease').trim();
  if (release.isNotEmpty) return release;
  final parts = Platform.operatingSystemVersion.split(' ');
  return parts.length > 1 ? parts[1] : '';
}
