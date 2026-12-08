import 'dart:io';

import 'discord_ipc.dart';
import 'unix_discord_pipe.dart';
import 'windows_discord_pipe.dart';

/// Named pipe su Windows, socket Unix su Linux.
DiscordPipe createDiscordPipe() =>
    Platform.isWindows ? WindowsDiscordPipe() : UnixDiscordPipe();
