import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:wonderflix/app/motion.dart';
import 'package:wonderflix/app/providers.dart';
import 'package:wonderflix/app/theme.dart';
import 'package:wonderflix/config/app_config.dart';
import 'package:wonderflix/core/platform/device_kind.dart';
import 'package:wonderflix/core/platform/host_platform.dart';
import 'package:wonderflix/core/platform/tv_provider.dart';
import 'package:wonderflix/features/home/hero_carousel.dart';
import 'package:wonderflix/features/library/server_events_binding.dart';
import 'package:wonderflix/l10n/gen/app_localizations.dart';
import 'package:wonderflix/ui/form_factor.dart';
import 'package:wonderflix/ui/wf_image.dart';

final testAppConfig = AppConfig(
  serverUrl: Uri.parse('https://media.example.com'),
  githubRepo: 'owner/repo',
  discordAppId: '1',
  supportUrl: Uri.parse('https://discord.gg/abc'),
);

/// I provider di base di ogni widget test, seguiti da [overrides]: per
/// [pumpApp] e [pumpAppRouter].
List<Override> _baseOverrides(
        {required bool carouselAutoplay,
        required bool tv,
        required List<Override> overrides}) =>
    [
      // Una sola fonte per la TV: il router e gli aggiornamenti leggono questo
      // provider, la `FormFactorScope` il parametro `tv`.
      if (!overrides.any((override) => override.origin == androidTvProvider))
        androidTvProvider.overrideWithValue(tv),
      // Nei test `defaultTargetPlatform` è android: senza questo ogni testo
      // direbbe "telefono".
      if (!overrides.any((override) => override.origin == deviceKindProvider))
        deviceKindProvider.overrideWithValue(tv ? DeviceKind.tv : DeviceKind.pc),
      // I testi di Windows, qualunque sia il sistema che fa girare i test.
      if (!overrides.any((override) => override.origin == hostPlatformProvider))
        hostPlatformProvider.overrideWithValue(HostPlatform.windows),
      // La configurazione di prova. Un test può sostituirla negli [overrides]
      // (per esempio senza `supportUrl`): due override dello stesso provider
      // farebbero lanciare il container.
      if (!overrides.any((override) => override.origin == appConfigProvider))
        appConfigProvider.overrideWithValue(testAppConfig),
      // Nessun WebSocket reale nei widget test.
      serverEventsBindingProvider.overrideWithValue(null),
      // Nessuna immagine di rete nei widget test. Un test può sostituire il
      // disegno negli [overrides] (per esempio per registrare gli indirizzi):
      // due override dello stesso provider farebbero lanciare il container.
      if (!overrides.any((override) => override.origin == imageBuilderProvider))
        imageBuilderProvider.overrideWithValue(
            (image, fit) => const ColoredBox(color: Color(0xFF333333))),
      // Un carosello che avanza da solo non si ferma mai (pumpAndSettle).
      carouselAutoplayProvider.overrideWithValue(carouselAutoplay),
      ...overrides,
    ];

/// Imposta la superficie di prova. `setSurfaceSize` da solo non cambia la
/// `MediaQuery` (resterebbe 800x600): la vista vera sì, come ridimensionare
/// la finestra.
Future<void> _setSurface(WidgetTester tester, Size size) async {
  await tester.binding.setSurfaceSize(size);
  tester.view.physicalSize = size * tester.view.devicePixelRatio;
  addTearDown(() {
    tester.view.resetPhysicalSize();
    return tester.binding.setSurfaceSize(null);
  });
}

/// Monta [child] con tema, localizzazione (italiana di default) e provider di
/// test.
///
/// Il carosello della Home non avanza da solo salvo [carouselAutoplay]:
/// non va sovrascritto di nuovo negli [overrides].
Future<void> pumpApp(
  WidgetTester tester,
  Widget child, {
  List<Override> overrides = const [],
  Size surfaceSize = const Size(1440, 900),
  Locale locale = const Locale('it'),
  MotionLevel motion = MotionLevel.reduced,
  bool carouselAutoplay = false,
  bool touch = false,
  bool tv = false,
}) async {
  await _setSurface(tester, surfaceSize);
  await tester.pumpWidget(ProviderScope(
    overrides: _baseOverrides(
        carouselAutoplay: carouselAutoplay, tv: tv, overrides: overrides),
    retry: (_, _) => null,
    child: MaterialApp(
      theme: buildWonderflixTheme(tv: tv),
      locale: locale,
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      builder: (context, child) => FormFactorScope(
          touchOverride: touch,
          tv: tv,
          child: WfMotionScope(motion: WfMotion(motion), child: child!)),
      home: child,
    ),
  ));
  await tester.pump();
}

/// Come [pumpApp], ma con un [router]: per i test che navigano.
Future<void> pumpAppRouter(
  WidgetTester tester,
  GoRouter router, {
  List<Override> overrides = const [],
  Size surfaceSize = const Size(1440, 900),
  bool touch = false,
  bool tv = false,
}) {
  addTearDown(router.dispose);
  return pumpAppRouterOf(tester, (_) => router,
      overrides: overrides, surfaceSize: surfaceSize, touch: touch, tv: tv);
}

/// Come [pumpAppRouter], ma il router si legge con [router] dallo stesso
/// `ProviderScope` dei provider (per esempio `routerProvider`, che segue la
/// sessione e si chiude con lo scope).
Future<void> pumpAppRouterOf(
  WidgetTester tester,
  GoRouter Function(WidgetRef ref) router, {
  List<Override> overrides = const [],
  Size surfaceSize = const Size(1440, 900),
  bool touch = false,
  bool tv = false,
}) async {
  await _setSurface(tester, surfaceSize);
  await tester.pumpWidget(ProviderScope(
    overrides:
        _baseOverrides(carouselAutoplay: false, tv: tv, overrides: overrides),
    retry: (_, _) => null,
    child: Consumer(
      builder: (context, ref, _) => MaterialApp.router(
        routerConfig: router(ref),
        theme: buildWonderflixTheme(tv: tv),
        locale: const Locale('it'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        builder: (context, child) => FormFactorScope(
            touchOverride: touch,
            tv: tv,
            child: WfMotionScope(
                motion: const WfMotion(MotionLevel.reduced), child: child!)),
      ),
    ),
  ));
  await tester.pump();
}
