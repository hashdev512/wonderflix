import 'dart:async';
import 'dart:collection';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:logging/logging.dart';

import '../device/dev_profile.dart';
import '../platform/host_platform.dart';
import '../platform/platform_info.dart' show currentHostPlatform;
import 'redact.dart';
import 'rotating_file_sink.dart';

/// Registro dell'app: riceve i messaggi di tutti i `Logger`, li scrive nel
/// file a rotazione (senza segreti) e tiene in memoria gli ultimi avvisi ed
/// errori per la diagnostica.
class AppLog {
  AppLog({
    this.sink,
    this.echo = false,
    this.console,
    this.maxRecentErrors = 50,
  });

  final RotatingFileSink? sink;

  /// Ripete i messaggi nella console (in debug).
  final bool echo;

  /// Nel browser, fuori dal debug: riceve i messaggi da INFO in su (già
  /// senza segreti), per leggerli negli strumenti per sviluppatori.
  final void Function(Level level, String text)? console;
  final int maxRecentErrors;

  final _recentErrors = ListQueue<String>();
  StreamSubscription<LogRecord>? _subscription;

  /// Ultimi avvisi ed errori, dal più vecchio, già senza segreti.
  List<String> get recentErrors => List.unmodifiable(_recentErrors);

  /// Inizia ad ascoltare `Logger.root` (tutti i livelli).
  void attach() {
    Logger.root.level = Level.ALL;
    _subscription ??= Logger.root.onRecord.listen(add);
  }

  Future<void> detach() async {
    await _subscription?.cancel();
    _subscription = null;
  }

  void add(LogRecord record) {
    final text = redactSecrets(formatLogRecord(record));
    sink?.write('$text\n');
    if (echo) {
      debugPrint(text);
    } else if (record.level >= Level.INFO) {
      console?.call(record.level, text);
    }
    if (record.level >= Level.WARNING) {
      _recentErrors.addLast(text);
      while (_recentErrors.length > maxRecentErrors) {
        _recentErrors.removeFirst();
      }
    }
  }
}

/// `2026-09-29 21:15:03.042 WARNING [player] messaggio`, con errore e stack
/// trace sulle righe seguenti.
String formatLogRecord(LogRecord record) {
  final t = record.time;
  String two(int n) => n.toString().padLeft(2, '0');
  final time = '${t.year}-${two(t.month)}-${two(t.day)} '
      '${two(t.hour)}:${two(t.minute)}:${two(t.second)}.'
      '${t.millisecond.toString().padLeft(3, '0')}';
  final buffer = StringBuffer(
      '$time ${record.level.name} [${record.loggerName}] ${record.message}');
  if (record.error != null) buffer.write('\n  ${record.error}');
  if (record.stackTrace != null) buffer.write('\n${record.stackTrace}');
  return buffer.toString();
}

/// `%LocalAppData%\WonderFlix\logs`, oppure `logs-<profilo>` per un profilo
/// di sviluppo (la cartella temporanea, se la variabile manca: Android).
/// Su Linux `$XDG_STATE_HOME/wonderflix/logs`, di default
/// `~/.local/state/wonderflix/logs` (spec §6.5).
Directory logsDirectory({Map<String, String>? env, HostPlatform? platform}) {
  final vars = env ?? Platform.environment;
  final folder = logsFolderFor(devProfile(vars));
  if ((platform ?? currentHostPlatform()) == HostPlatform.linux) {
    return Directory('${_linuxStateHome(vars)}/wonderflix/$folder');
  }
  final base = vars['LOCALAPPDATA'];
  final root = base == null || base.isEmpty ? Directory.systemTemp.path : base;
  final sep = Platform.pathSeparator;
  return Directory('$root${sep}WonderFlix$sep$folder');
}

/// `$XDG_STATE_HOME` se è un percorso assoluto (le specifiche XDG ignorano
/// quelli relativi), altrimenti `$HOME/.local/state`.
String _linuxStateHome(Map<String, String> env) {
  final state = env['XDG_STATE_HOME'];
  if (state != null && state.startsWith('/')) return state;
  final home = env['HOME'];
  if (home != null && home.isNotEmpty) return '$home/.local/state';
  return Directory.systemTemp.path;
}

/// Sovrascritto in `main()` con il registro collegato al file. Di default
/// (test) tiene solo gli errori in memoria.
final appLogProvider = Provider<AppLog>((ref) => AppLog());

final logsDirectoryProvider = Provider<Directory>(
    (ref) => logsDirectory(platform: ref.watch(hostPlatformProvider)));
