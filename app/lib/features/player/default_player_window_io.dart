import '../../core/platform/host_platform.dart';
import '../../core/platform/platform_info.dart';
import 'android_mobile_player_window.dart';
import 'player_window.dart';
import 'tv_player_window.dart';

PlayerWindow createPlayerWindow() => switch (currentHostPlatform()) {
      HostPlatform.androidTv => TvPlayerWindow(),
      HostPlatform.android => AndroidMobilePlayerWindow(),
      _ => WindowManagerPlayerWindow(),
    };
