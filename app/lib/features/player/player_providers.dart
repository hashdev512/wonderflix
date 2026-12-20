import 'dart:async';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:logging/logging.dart';

import '../../app/providers.dart';
import '../../core/jellyfin/android_tv_profile.dart';
import '../../core/jellyfin/browser_probe.dart';
import '../../core/jellyfin/browser_profile.dart';
import '../../core/jellyfin/media_url.dart';
import '../../core/jellyfin/playback_api.dart';
import '../../core/media_session/media_session.dart';
import '../../core/media_session/mirrored_media_session.dart';
import '../../core/platform/tv_provider.dart';
import '../../core/video/default_video_engine.dart';
import '../../core/video/video_engine.dart';
import '../../ui/wf_image.dart';
import '../discord/discord_providers.dart';
import 'default_player_window.dart';
import 'playback_service.dart';
import 'player_settings.dart';
import 'player_window.dart';

final playbackApiProvider = Provider<PlaybackApi>((ref) {
  final http = ref.watch(jellyfinHttpProvider);
  final tvCaps = ref.watch(decoderCapsProvider);
  if (tvCaps != null) {
    final tv = ref.watch(androidTvProvider);
    return PlaybackApi(http,
        profile: (b) =>
            buildAndroidTvDeviceProfile(tvCaps, maxBitrate: b, tv: tv));
  }
  if (!kIsWeb) return PlaybackApi(http);
  final caps = probeBrowser();
  _log.info('capacità del browser: $caps');
  return PlaybackApi(http,
      profile: (b) => buildBrowserDeviceProfile(caps, maxBitrate: b));
});

final _log = Logger('player');

final playbackServiceProvider = Provider<PlaybackService>((ref) {
  final http = ref.watch(jellyfinHttpProvider);
  return PlaybackService(
    api: ref.watch(playbackApiProvider),
    serverUrl: ref.watch(appConfigProvider).serverUrl,
    authorization: () => http.authorizationHeader,
    mediaToken: kIsWeb ? () => http.token : null,
    capConvertedVideo: kIsWeb,
    // Solo per provare il ripiego: --dart-define=wfBreakDirectPlay=true
    breakDirectPlay: const bool.fromEnvironment('wfBreakDirectPlay'),
  );
});

/// Crea un motore video per ogni riproduzione; nei test si usa un motore finto.
/// La decodifica hardware segue le impostazioni (vale dal video successivo).
final videoEngineFactoryProvider = Provider<VideoEngine Function()>((ref) {
  final hardware =
      ref.watch(playerSettingsProvider.select((s) => s.hardwareDecoding));
  return () => createVideoEngine(hardwareDecoding: hardware);
});

final playerWindowProvider =
    Provider<PlayerWindow>((ref) => createPlayerWindow());

/// Immagine che richiede l'header di autenticazione (mosaici trickplay).
final authImageProvider = Provider<ImageProvider Function(String url)>((ref) {
  final http = ref.watch(jellyfinHttpProvider);
  // Nel browser il token va nell'URL: l'header farebbe un preflight CORS.
  if (kIsWeb) {
    return (url) => CachedNetworkImageProvider(
          withApiKey(url, http.token ?? ''),
          cacheManager: wonderflixImageCache,
        );
  }
  return (url) => CachedNetworkImageProvider(
        url,
        headers: {'Authorization': http.authorizationHeader},
        cacheManager: wonderflixImageCache,
      );
});

/// Pannello media di sistema. Di default non fa nulla; `main` lo sostituisce
/// con SMTC se è disponibile.
final systemMediaSessionProvider = Provider<MediaSession>((ref) {
  final session = NoopMediaSession();
  ref.onDispose(() => unawaited(session.dispose()));
  return session;
});

/// Sessione media condivisa da tutta l'app (una sola, anche passando da un
/// episodio all'altro): il pannello di sistema, che gestisce anche i tasti,
/// più l'attività su Discord.
final mediaSessionProvider = Provider<MediaSession>((ref) =>
    MirroredMediaSession(
      primary: ref.watch(systemMediaSessionProvider),
      mirrors: [ref.watch(discordSessionProvider)],
    ));
