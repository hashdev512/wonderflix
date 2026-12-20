import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/platform/host_platform.dart';
import '../core/platform/tv_provider.dart';
import '../core/push/notification_taps.dart';
import '../features/auth/session_controller.dart';
import '../features/settings/appearance_settings.dart';
import '../features/settings/locale_controller.dart';
import '../features/update/update_gate.dart';
import '../features/watch_party/watch_party_routing.dart';
import '../l10n/gen/app_localizations.dart';
import '../ui/form_factor.dart';
import '../ui/tv_focusable.dart';
import 'motion.dart';
import 'platform_startup.dart';
import 'router.dart';
import 'shell_panels.dart';
import 'theme.dart';

/// Flusso di rotte dal tocco sulle notifiche ad app aperta; sostituibile nei test.
final notificationTapStreamProvider =
    Provider<Stream<String>>((ref) => notificationTapStream());

class WonderflixApp extends ConsumerStatefulWidget {
  const WonderflixApp({super.key});

  @override
  ConsumerState<WonderflixApp> createState() => _WonderflixAppState();
}

class _WonderflixAppState extends ConsumerState<WonderflixApp> {
  late final VoidCallback _stopWatchingFocus;
  StreamSubscription<String>? _notificationTaps;
  String? _pendingTapRoute;

  @override
  void initState() {
    super.initState();
    // Una sola volta all'avvio: riparte dai profili salvati (nessuno →
    // accesso, uno → lo apre, più di uno → "Chi guarda?").
    unawaited(ref.read(sessionControllerProvider.notifier).restore());
    // Rilegge "Effetti di animazione" quando la finestra torna in primo
    // piano: un cambio nelle impostazioni di Windows vale senza riavviare.
    _stopWatchingFocus = watchWindowFocus(
        () => ref.read(systemAnimationsProvider.notifier).refresh());
    if (ref.read(hostPlatformProvider) == HostPlatform.android) {
      _notificationTaps = ref
          .read(notificationTapStreamProvider)
          .listen(_onNotificationTap);
    }
  }

  @override
  void dispose() {
    unawaited(_notificationTaps?.cancel());
    _stopWatchingFocus();
    super.dispose();
  }

  void _onNotificationTap(String route) {
    if (!mounted || ref.read(updateBlockedProvider)) return;
    switch (ref.read(sessionControllerProvider)) {
      case SessionSignedIn():
        _pendingTapRoute = null;
        _navigateToTap(route);
      case SessionStarting():
        _pendingTapRoute = route;
      case SessionSignedOut():
      case SessionChoosingProfile():
      case SessionUnreachable():
        _pendingTapRoute = null;
    }
  }

  void _navigateToTap(String route) {
    if (!mounted || ref.read(updateBlockedProvider)) return;
    if (ref.exists(shellPanelProvider)) {
      ref.read(shellPanelProvider.notifier).close();
    }
    ref.read(routerProvider).go(route);
  }

  @override
  Widget build(BuildContext context) {
    ref.listen<SessionState>(sessionControllerProvider, (_, next) {
      switch (next) {
        case SessionSignedIn():
          final pending = _pendingTapRoute;
          if (pending == null) return;
          _pendingTapRoute = null;
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (!mounted) return;
            if (ref.read(sessionControllerProvider) is SessionSignedIn) {
              _navigateToTap(pending);
            }
          });
        case SessionStarting():
          break;
        case SessionSignedOut():
        case SessionChoosingProfile():
        case SessionUnreachable():
          _pendingTapRoute = null;
      }
    });
    // Il watch party apre il player quando il gruppo sceglie cosa guardare.
    ref.watch(watchPartyRoutingProvider);
    final motion = WfMotion(ref.watch(motionLevelProvider));
    // Un'unica fonte per la TV (anche il router e gli aggiornamenti la usano).
    final tv = ref.watch(androidTvProvider);
    return MaterialApp.router(
      title: 'WonderFlix',
      debugShowCheckedModeBanner: false,
      theme: buildWonderflixTheme(tv: tv),
      locale: ref.watch(localeProvider),
      routerConfig: ref.watch(routerProvider),
      // Avvisi di aggiornamento sopra tutte le schermate. Nel browser non
      // servono: il sito è sempre all'ultima versione.
      builder: (context, child) {
        final page = child ?? const SizedBox.shrink();
        final scoped = FormFactorScope(
          tv: tv,
          child: WfMotionScope(
            motion: motion,
            child: kIsWeb ? page : UpdateGate(child: page),
          ),
        );
        // OK vale come Invio, su/giù escono dai campi di testo.
        return tv
            ? Shortcuts(shortcuts: tvShortcuts, child: scoped)
            : scoped;
      },
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      // Italiano per primo: è la lingua di ripiego se Windows usa altre lingue.
      supportedLocales: const [Locale('it'), Locale('en')],
    );
  }
}
