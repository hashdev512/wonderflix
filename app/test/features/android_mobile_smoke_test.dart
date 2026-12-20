import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:wonderflix/app/motion.dart';
import 'package:wonderflix/app/navigation.dart';
import 'package:wonderflix/app/providers.dart';
import 'package:wonderflix/app/router.dart';
import 'package:wonderflix/app/shell_bottom_bar.dart';
import 'package:wonderflix/app/theme.dart';
import 'package:wonderflix/core/jellyfin/item_models.dart';
import 'package:wonderflix/core/platform/device_kind.dart';
import 'package:wonderflix/core/platform/host_platform.dart';
import 'package:wonderflix/core/platform/tv_provider.dart';
import 'package:wonderflix/core/push/web_push.dart';
import 'package:wonderflix/core/social/notifications_models.dart';
import 'package:wonderflix/features/account/account_providers.dart';
import 'package:wonderflix/features/auth/profiles_state.dart';
import 'package:wonderflix/features/auth/session_controller.dart';
import 'package:wonderflix/features/home/hero_carousel.dart';
import 'package:wonderflix/features/home/home_providers.dart';
import 'package:wonderflix/features/home/home_screen.dart';
import 'package:wonderflix/features/library/library_providers.dart';
import 'package:wonderflix/features/library/server_events_binding.dart';
import 'package:wonderflix/features/player/playback_service.dart';
import 'package:wonderflix/features/player/player_providers.dart';
import 'package:wonderflix/features/player/player_screen.dart';
import 'package:wonderflix/features/player/player_settings.dart';
import 'package:wonderflix/features/player/player_volume.dart';
import 'package:wonderflix/features/settings/device_push_controller.dart';
import 'package:wonderflix/features/settings/device_push_tile.dart';
import 'package:wonderflix/features/settings/language_preferences.dart';
import 'package:wonderflix/features/settings/notification_prefs_controller.dart';
import 'package:wonderflix/features/settings/settings_screen.dart';
import 'package:wonderflix/features/social/social_providers.dart';
import 'package:wonderflix/features/update/release_info.dart';
import 'package:wonderflix/features/update/update_banner.dart';
import 'package:wonderflix/features/update/update_controller.dart';
import 'package:wonderflix/features/update/update_gate.dart';
import 'package:wonderflix/features/watch_party/watch_party_directory.dart';
import 'package:wonderflix/features/watch_party/watch_party_providers.dart';
import 'package:wonderflix/l10n/gen/app_localizations.dart';
import 'package:wonderflix/ui/form_factor.dart';
import 'package:wonderflix/ui/wf_image.dart';

import '../support/collections_fakes.dart';
import '../support/fake_session_controller.dart';
import '../support/home_fakes.dart';
import '../support/library_fakes.dart';
import '../support/notifications_fakes.dart';
import '../support/playback_fakes.dart';
import '../support/profile_fakes.dart';
import '../support/pump_app.dart';
import '../support/requests_fakes.dart';
import '../support/settings_fakes.dart';
import '../support/social_fakes.dart';
import '../support/test_data.dart';
import '../support/update_fakes.dart';
import '../support/watch_party_fakes.dart';

const _viewports = [
  (name: 'telefono verticale (390×844)', size: Size(390, 844)),
  (name: 'telefono orizzontale (844×390)', size: Size(844, 390)),
  (name: 'tablet verticale (768×1024)', size: Size(768, 1024)),
];

const _safeBottom = 24.0;

void main() {
  setUpAll(() => initializeDateFormatting());

  final l = lookupAppLocalizations(const Locale('it'));

  late SharedPreferences prefs;
  late FakeWebPush webPush;
  late FakeNotificationsApi notificationsApi;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    prefs = await SharedPreferences.getInstance();
    webPush = FakeWebPush(
      isFcm: true,
      keys: const PushKeys(endpoint: 'fcm-tok', p256dh: '', auth: ''),
    );
    notificationsApi = FakeNotificationsApi(
      fcmAvailable: true,
      types: const [
        NotificationTypePref(type: 'NewTitles', enabled: true),
      ],
    );
  });

  tearDown(() => webPush.tokenController.close());

  FakeLibraryApi populatedLibrary() => FakeLibraryApi()
    ..resumeItems = [
      testItem(id: 'r1', name: 'Oppenheimer', playedPercentage: 30),
    ]
    ..onItems = (query, start, limit) {
      if (query.favoritesOnly) {
        return pageOf([testItem(id: 'f1', name: 'Interstellar')]);
      }
      return query.kinds.contains(ItemKind.series)
          ? pageOf([testItem(id: 's1', name: 'The Bear', kind: ItemKind.series)])
          : pageOf([testItem(id: 'm1', name: 'Dune')]);
    };

  List<Override> androidBaseOverrides({
    SocialFeatures features = const SocialFeatures(push: true, fcmPush: true),
  }) =>
      [
        hostPlatformProvider.overrideWithValue(HostPlatform.android),
        androidTvProvider.overrideWithValue(false),
        deviceKindProvider.overrideWithValue(DeviceKind.phone),
        sharedPreferencesProvider.overrideWithValue(prefs),
        profilesProvider.overrideWith(
          () => FixedProfiles(const ProfilesState(activeUserId: 'u1')),
        ),
        webPushProvider.overrideWithValue(webPush),
        notificationsApiProvider.overrideWithValue(notificationsApi),
        socialAvailabilityProvider.overrideWith(
          () => FakeSocialAvailability(features),
        ),
      ];

  List<Override> shellOverrides({
    required FakeLibraryApi library,
    SocialFeatures features = const SocialFeatures(push: true, fcmPush: true),
  }) =>
      [
        hostPlatformProvider.overrideWithValue(HostPlatform.android),
        androidTvProvider.overrideWithValue(false),
        deviceKindProvider.overrideWithValue(DeviceKind.phone),
        sharedPreferencesProvider.overrideWithValue(prefs),
        profilesProvider.overrideWith(
          () => FixedProfiles(const ProfilesState(activeUserId: 'u1')),
        ),
        webPushProvider.overrideWithValue(webPush),
        notificationsApiProvider.overrideWithValue(notificationsApi),
        watchPartyEventsProvider.overrideWithValue(const Stream.empty()),
        watchPartyDirectoryProvider
            .overrideWith(() => FakeWatchPartyDirectory(const [])),
        syncPlayApiProvider.overrideWithValue(FakeSyncPlayApi()),
        ...homeOverrides(
          library: library,
          home: FakeHomeApi(),
          prefs: FakeDisplayPreferencesApi(),
          features: features,
          requests: FakeRequestsApi(),
          collections: FakeCollectionsApi(),
          social: FakeSocialApi(),
        ),
      ];

  Future<void> settleFrames(WidgetTester tester, [int count = 6]) async {
    for (var i = 0; i < count; i++) {
      await tester.pump();
    }
  }

  Future<void> setSurface(WidgetTester tester, Size size) async {
    await tester.binding.setSurfaceSize(size);
    tester.view.physicalSize = size * tester.view.devicePixelRatio;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      return tester.binding.setSurfaceSize(null);
    });
  }

  group('AppShell + HomeScreen su Android mobile', () {
    for (final vp in _viewports) {
      testWidgets('nessun overflow e ShellBottomBar visibile — ${vp.name}',
          (tester) async {
        final router = GoRouter(
          initialLocation: '/home',
          routes: [
            ShellRoute(
              builder: appShellBuilder,
              routes: [
                GoRoute(
                  path: '/home',
                  builder: (context, state) => const HomeScreen(),
                ),
              ],
            ),
          ],
        );
        await pumpAppRouter(
          tester,
          router,
          surfaceSize: vp.size,
          touch: true,
          overrides: shellOverrides(library: populatedLibrary()),
        );
        await settleFrames(tester);

        expect(tester.takeException(), isNull);
        expect(find.byType(ShellBottomBar), findsOneWidget);
        expect(find.text('Stasera'), findsOneWidget);
      });
    }
  });

  group('SettingsScreen su Android mobile', () {
    for (final vp in _viewports) {
      testWidgets(
          'nessun overflow, voci desktop nascoste, testi Android e DevicePushTile — ${vp.name}',
          (tester) async {
        await pumpApp(
          tester,
          const Scaffold(body: SettingsScreen()),
          surfaceSize: vp.size,
          touch: true,
          overrides: [
            ...androidBaseOverrides(),
            accountAvailableProvider.overrideWithValue(false),
            clientInfoProvider.overrideWithValue(testClientInfo),
            sessionControllerProvider.overrideWith(
              () => FakeSessionController(const SessionSignedIn(testUser)),
            ),
            userConfigApiProvider.overrideWithValue(FakeUserConfigApi()),
            socialApiProvider.overrideWithValue(FakeSocialApi()),
            displayPreferencesApiProvider
                .overrideWithValue(FakeDisplayPreferencesApi()),
            homeApiProvider.overrideWithValue(FakeHomeApi()),
          ],
        );
        await settleFrames(tester);

        expect(tester.takeException(), isNull);
        // Voci solo desktop nascoste.
        expect(find.byKey(const ValueKey('settings-section-discord')),
            findsNothing);
        expect(find.byKey(const ValueKey('settings-nav-discord')),
            findsNothing);
        expect(find.text('Decodifica hardware'), findsNothing);
        expect(find.text('Apri la cartella dei log'), findsNothing);
        // Testi e icone specifici di Android mobile.
        expect(find.textContaining('Rimuovi animazioni'), findsOneWidget);
        expect(find.byIcon(LucideIcons.smartphone), findsNWidgets(2));
        expect(find.byIcon(LucideIcons.monitor), findsNothing);
        expect(find.text('Questo dispositivo'), findsNWidgets(2));
        expect(find.text('Questo PC'), findsNothing);
        // Push FCM sul dispositivo visibili con fcmPush + fcmAvailable.
        expect(find.byType(DevicePushTile), findsOneWidget);
        expect(find.text(l.devicePushActivate), findsOneWidget);
        expect(tester.takeException(), isNull);
      });
    }
  });

  group('PlayerScreen su Android mobile', () {
    for (final vp in _viewports) {
      testWidgets('nessun overflow con controlli touch — ${vp.name}',
          (tester) async {
        final engine = FakeVideoEngine()..engineTracks = testEngineTracks;
        final window = FakePlayerWindow();
        final playback = FakePlaybackApi();
        final library = FakeLibraryApi()
          ..itemsById['e4'] = testItem(
            id: 'e4',
            name: 'Pilot',
            kind: ItemKind.episode,
            seriesName: 'Breaking Bad',
            seriesId: 's1',
            index: 4,
            seasonIndex: 1,
          );
        final router = GoRouter(
          routes: [
            GoRoute(
              path: '/',
              builder: (context, state) => const Scaffold(body: Text('home')),
            ),
            GoRoute(
              path: '/play/:id',
              builder: (context, state) => PlayerScreen(
                args: (
                  itemId: state.pathParameters['id']!,
                  start: playerStartFrom(state.uri),
                  party: null,
                ),
              ),
            ),
          ],
        );
        await pumpAppRouter(
          tester,
          router,
          surfaceSize: vp.size,
          touch: true,
          overrides: [
            ...androidBaseOverrides(),
            libraryApiProvider.overrideWithValue(library),
            playbackApiProvider.overrideWithValue(playback),
            playbackServiceProvider.overrideWithValue(
              PlaybackService(
                api: playback,
                serverUrl: testServerUrl,
                authorization: () => 'MediaBrowser Token="t1"',
              ),
            ),
            videoEngineFactoryProvider.overrideWithValue(() => engine),
            playerWindowProvider.overrideWithValue(window),
            mediaSessionProvider.overrideWithValue(FakeMediaSession()),
            playerSettingsProvider.overrideWith(
              () => FakePlayerSettings(const PlayerSettings()),
            ),
            playerVolumeProvider.overrideWith(() => FakePlayerVolume(100)),
            sessionControllerProvider.overrideWith(
              () => FakeSessionController(const SessionSignedIn(testUser)),
            ),
            authImageProvider.overrideWithValue(
              (url) => MemoryImage(Uint8List.fromList(transparentPng)),
            ),
          ],
        );
        unawaited(router.push('/play/e4'));
        await tester.pumpAndSettle();

        expect(tester.takeException(), isNull);
        expect(find.byType(PlayerScreen), findsOneWidget);
        expect(find.byKey(const Key('player-controls-bottom')), findsOneWidget);

        // Smonta il player e lascia scadere i timer di reporting.
        await tester.pumpWidget(const SizedBox());
        await tester.pump(const Duration(seconds: 3));
      });
    }
  });

  group('UpdateGate + AppShell su Android mobile', () {
    for (final vp in _viewports) {
      testWidgets(
          'UpdateBanner Android con "Aggiorna ora" sopra ShellBottomBar — ${vp.name}',
          (tester) async {
        final controller = FakeUpdateController(
          UpdateState(
            release: testRelease(),
            installer: File('WonderFlix-Android-0.2.0.apk'),
          ),
        );
        final router = GoRouter(
          initialLocation: '/home',
          routes: [
            ShellRoute(
              builder: appShellBuilder,
              routes: [
                GoRoute(
                  path: '/home',
                  builder: (context, state) => const HomeScreen(),
                ),
              ],
            ),
          ],
        );
        addTearDown(router.dispose);

        await setSurface(tester, vp.size);
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              ...shellOverrides(library: populatedLibrary()),
              appConfigProvider.overrideWithValue(testAppConfig),
              serverEventsBindingProvider.overrideWithValue(null),
              imageBuilderProvider.overrideWithValue(
                (image, fit) => const ColoredBox(color: Color(0xFF333333)),
              ),
              carouselAutoplayProvider.overrideWithValue(false),
              updateControllerProvider.overrideWith(() => controller),
            ],
            retry: (_, _) => null,
            child: MaterialApp.router(
              routerConfig: router,
              theme: buildWonderflixTheme(),
              locale: const Locale('it'),
              localizationsDelegates: AppLocalizations.localizationsDelegates,
              supportedLocales: AppLocalizations.supportedLocales,
              builder: (context, child) => MediaQuery(
                data: MediaQuery.of(context).copyWith(
                  padding: const EdgeInsets.only(bottom: _safeBottom),
                  viewInsets: EdgeInsets.zero,
                ),
                child: FormFactorScope(
                  touchOverride: true,
                  tv: false,
                  child: WfMotionScope(
                    motion: const WfMotion(MotionLevel.reduced),
                    child: UpdateGate(child: child!),
                  ),
                ),
              ),
            ),
          ),
        );
        await settleFrames(tester);

        expect(tester.takeException(), isNull);
        final container = ProviderScope.containerOf(
          tester.element(find.byType(UpdateGate)),
        );
        expect(container.read(updateTargetProvider), UpdateTarget.android);
        expect(find.byType(ShellBottomBar), findsOneWidget);
        expect(find.byType(UpdateBanner), findsOneWidget);
        expect(find.text(l.updateInstallNow), findsOneWidget);
        expect(find.text(l.updateRestartNow), findsNothing);

        final positioned = tester.widget<Positioned>(
          find
              .ancestor(
                of: find.byType(UpdateBanner),
                matching: find.byType(Positioned),
              )
              .first,
        );
        expect(positioned.bottom, shellBottomBarHeight + _safeBottom + 12);

        final bannerRect = tester.getRect(find.byType(UpdateBanner));
        final bottomBarRect = tester.getRect(find.byType(ShellBottomBar));
        expect(
          bannerRect.bottom,
          lessThanOrEqualTo(bottomBarRect.top),
          reason: 'UpdateBanner deve restare sopra ShellBottomBar',
        );
      });
    }
  });
}
