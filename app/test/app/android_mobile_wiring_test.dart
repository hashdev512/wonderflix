import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:wonderflix/app/app.dart';
import 'package:wonderflix/app/app_shell.dart';
import 'package:wonderflix/app/providers.dart';
import 'package:wonderflix/app/router.dart';
import 'package:wonderflix/app/shell_panels.dart';
import 'package:wonderflix/core/platform/device_kind.dart';
import 'package:wonderflix/core/platform/host_platform.dart';
import 'package:wonderflix/core/platform/tv_provider.dart';
import 'package:wonderflix/core/push/notification_taps.dart';
import 'package:wonderflix/core/push/web_push.dart';
import 'package:wonderflix/features/social/social_providers.dart';
import 'package:wonderflix/core/system/animation_preference.dart';
import 'package:wonderflix/features/auth/profiles_state.dart';
import 'package:wonderflix/features/auth/session_controller.dart';
import 'package:wonderflix/features/library/server_events_binding.dart';
import 'package:wonderflix/features/settings/appearance_settings.dart';
import 'package:wonderflix/features/settings/device_push_controller.dart';
import 'package:wonderflix/features/settings/notification_prefs_controller.dart';
import 'package:wonderflix/features/update/update_controller.dart';
import 'package:wonderflix/features/update/update_gate.dart';
import 'package:wonderflix/features/watch_party/watch_party_directory.dart';
import 'package:wonderflix/features/watch_party/watch_party_providers.dart';
import 'package:wonderflix/features/watch_party/watch_party_routing.dart';
import 'package:wonderflix/ui/wf_image.dart';

import '../support/fake_session_controller.dart';
import '../support/home_fakes.dart';
import '../support/library_fakes.dart';
import '../support/notifications_fakes.dart';
import '../support/profile_fakes.dart';
import '../support/pump_app.dart';
import '../support/social_fakes.dart';
import '../support/test_data.dart';
import '../support/update_fakes.dart';
import '../support/watch_party_fakes.dart';

const _fcmKey = 'push.endpoint.android-fcm.u1';

class _FixedAnimationPreference implements AnimationPreference {
  const _FixedAnimationPreference(this.enabled);

  final bool enabled;

  @override
  bool animationsEnabled() => enabled;
}

/// Delega al `WebPush` creato dalla piattaforma e conta le chiamate a
/// [consumePendingToken].
class _SpyWebPush implements WebPush {
  _SpyWebPush(this.inner);

  final WebPush inner;
  int consumePendingCalls = 0;

  @override
  bool get isFcm => inner.isFcm;

  @override
  String get scope => inner.scope;

  @override
  Stream<String> get tokenRefreshes => inner.tokenRefreshes;

  @override
  Future<PushAvailability> availability() => inner.availability();

  @override
  Future<PushKeys?> subscribe(String vapidPublicKey) =>
      inner.subscribe(vapidPublicKey);

  @override
  Future<void> unsubscribeBrowser() => inner.unsubscribeBrowser();

  @override
  Future<String?> consumePendingToken() {
    consumePendingCalls++;
    return inner.consumePendingToken();
  }
}

typedef _AppHarness = ({
  ProviderContainer container,
  FakeSessionController session,
  FakeUpdateController update,
  GoRouter router,
});

void main() {
  late SharedPreferences prefs;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    prefs = await SharedPreferences.getInstance();
  });

  String locationOf(GoRouter router) =>
      router.routerDelegate.currentConfiguration.uri.toString();

  Future<void> setSurface(WidgetTester tester, Size size) async {
    await tester.binding.setSurfaceSize(size);
    tester.view.physicalSize = size * tester.view.devicePixelRatio;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      return tester.binding.setSurfaceSize(null);
    });
  }

  GoRouter buildTestRouter(Ref ref) {
    final sessionNotifier =
        ValueNotifier<SessionState>(ref.read(sessionControllerProvider));
    ref.listen(
      sessionControllerProvider,
      (_, next) => sessionNotifier.value = next,
    );
    final router = GoRouter(
      initialLocation: ref.read(initialNotificationRouteProvider) ?? '/splash',
      refreshListenable: sessionNotifier,
      redirect: (context, state) =>
          sessionRedirect(sessionNotifier.value, state.uri.toString()),
      routes: [
        for (final path in const [
          '/splash',
          '/login',
          '/profiles',
          '/unreachable',
          '/home',
          '/inbox',
          '/settings',
          '/item/:id',
        ])
          GoRoute(
            path: path,
            pageBuilder: (context, state) => NoTransitionPage<void>(
              key: state.pageKey,
              child: Scaffold(body: Text('route:${state.uri}')),
            ),
          ),
      ],
    );
    ref.onDispose(() {
      router.dispose();
      sessionNotifier.dispose();
    });
    return router;
  }

  UpdateState mandatoryUpdateState() => UpdateState(
        release: testRelease(minVersion: '0.2.0'),
        mandatory: true,
        installer: File('WonderFlix-Android-0.2.0.apk'),
      );

  Future<_AppHarness> pumpAppWithTestRouter(
    WidgetTester tester, {
    required Stream<String> taps,
    SessionState initialSession = const SessionSignedIn(testUser),
    HostPlatform platform = HostPlatform.android,
    bool tv = false,
    UpdateState initialUpdate = const UpdateState(),
  }) async {
    final session = FakeSessionController(initialSession);
    final update = FakeUpdateController(initialUpdate);
    final web = FakeWebPush();
    addTearDown(web.tokenController.close);

    await setSurface(tester, const Size(1440, 900));
    await tester.pumpWidget(
      ProviderScope(
        retry: (_, _) => null,
        overrides: [
          appConfigProvider.overrideWithValue(testAppConfig),
          sharedPreferencesProvider.overrideWithValue(prefs),
          androidTvProvider.overrideWithValue(tv),
          deviceKindProvider.overrideWithValue(
            tv
                ? DeviceKind.tv
                : platform == HostPlatform.android
                    ? DeviceKind.phone
                    : DeviceKind.pc,
          ),
          hostPlatformProvider.overrideWithValue(platform),
          animationPreferenceProvider
              .overrideWithValue(const _FixedAnimationPreference(false)),
          serverEventsBindingProvider.overrideWithValue(null),
          watchPartyRoutingProvider.overrideWithValue(null),
          watchPartyDirectoryProvider.overrideWith(FakeWatchPartyDirectory.new),
          syncPlayApiProvider.overrideWithValue(FakeSyncPlayApi()),
          imageBuilderProvider.overrideWithValue(
            (image, fit) => const ColoredBox(color: Color(0xFF333333)),
          ),
          sessionControllerProvider.overrideWith(() => session),
          profilesProvider.overrideWith(
            () => FixedProfiles(const ProfilesState(activeUserId: 'u1')),
          ),
          updateControllerProvider.overrideWith(() => update),
          notificationsApiProvider.overrideWithValue(FakeNotificationsApi()),
          webPushProvider.overrideWithValue(web),
          notificationTapStreamProvider.overrideWithValue(taps),
          routerProvider.overrideWith(buildTestRouter),
          ...socialTestOverrides(
            FakeSocialApi(),
            features: const SocialFeatures(friends: true, inbox: true),
            session: false,
          ),
        ],
        child: const WonderflixApp(),
      ),
    );
    await tester.pumpAndSettle();

    final container =
        ProviderScope.containerOf(tester.element(find.byType(WonderflixApp)));
    return (
      container: container,
      session: session,
      update: update,
      router: container.read(routerProvider),
    );
  }

  group('cold-start initialNotificationRouteProvider', () {
    testWidgets(
      'routerProvider redirects through /splash?from=... and lands on target '
      'route once SessionSignedIn',
      (tester) async {
        const target = '/item/42?season=s1';
        final session = FakeSessionController(const SessionStarting());
        final web = FakeWebPush();
        addTearDown(web.tokenController.close);
        late GoRouter router;

        await pumpAppRouterOf(
          tester,
          (ref) => router = ref.watch(routerProvider),
          overrides: [
            initialNotificationRouteProvider.overrideWithValue(target),
            sharedPreferencesProvider.overrideWithValue(prefs),
            notificationsApiProvider.overrideWithValue(FakeNotificationsApi()),
            webPushProvider.overrideWithValue(web),
            ...homeOverrides(
              library: FakeLibraryApi()
                ..itemsById['42'] = testItem(id: '42', name: 'Dune'),
              session: session,
            ),
            watchPartyDirectoryProvider
                .overrideWith(FakeWatchPartyDirectory.new),
            syncPlayApiProvider.overrideWithValue(FakeSyncPlayApi()),
            watchPartyEventsProvider.overrideWithValue(const Stream.empty()),
          ],
        );

        final splashUri = Uri.parse(locationOf(router));
        expect(splashUri.path, '/splash');
        expect(splashUri.queryParameters['from'], target);

        session.set(const SessionSignedIn(testUser));
        await tester.pump();
        expect(locationOf(router), target);
        await tester.pumpWidget(const SizedBox());
      },
    );

    testWidgets(
      'routerProvider defaults to /splash and lands on /home when '
      'initialNotificationRouteProvider is null',
      (tester) async {
        final session = FakeSessionController(const SessionStarting());
        final web = FakeWebPush();
        addTearDown(web.tokenController.close);
        late GoRouter router;

        await pumpAppRouterOf(
          tester,
          (ref) => router = ref.watch(routerProvider),
          overrides: [
            initialNotificationRouteProvider.overrideWithValue(null),
            sharedPreferencesProvider.overrideWithValue(prefs),
            notificationsApiProvider.overrideWithValue(FakeNotificationsApi()),
            webPushProvider.overrideWithValue(web),
            ...homeOverrides(library: FakeLibraryApi(), session: session),
            watchPartyDirectoryProvider
                .overrideWith(FakeWatchPartyDirectory.new),
            syncPlayApiProvider.overrideWithValue(FakeSyncPlayApi()),
            watchPartyEventsProvider.overrideWithValue(const Stream.empty()),
          ],
        );

        expect(locationOf(router), '/splash');

        session.set(const SessionSignedIn(testUser));
        await tester.pump();
        expect(locationOf(router), '/home');
        await tester.pumpWidget(const SizedBox());
      },
    );
  });

  group('warm-start notificationTapStreamProvider', () {
    testWidgets('navigates to tapped route when SessionSignedIn on Android',
        (tester) async {
      final taps = StreamController<String>.broadcast();
      addTearDown(taps.close);

      final app = await pumpAppWithTestRouter(tester, taps: taps.stream);
      expect(locationOf(app.router), '/home');

      taps.add('/item/42?season=s1');
      await tester.pumpAndSettle();

      expect(locationOf(app.router), '/item/42?season=s1');
      await tester.pumpWidget(const SizedBox());
    });

    for (final panel in [ShellPanel.inbox, ShellPanel.friends]) {
      testWidgets('closes open ${panel.name} panel when navigating on tap',
          (tester) async {
        final taps = StreamController<String>.broadcast();
        addTearDown(taps.close);

        final app = await pumpAppWithTestRouter(tester, taps: taps.stream);
        final panelStates = <ShellPanel>[];
        final sub = app.container.listen(
          shellPanelProvider,
          (_, next) => panelStates.add(next),
        );
        addTearDown(sub.close);

        app.container.read(shellPanelProvider.notifier).open(panel);
        await tester.pump();
        expect(app.container.read(shellPanelProvider), panel);

        taps.add('/settings');
        await tester.pumpAndSettle();

        expect(app.container.read(shellPanelProvider), ShellPanel.none);
        expect(panelStates, contains(ShellPanel.none));
        expect(locationOf(app.router), '/settings');
        await tester.pumpWidget(const SizedBox());
      });
    }

    testWidgets('ignores tap when updateBlockedProvider is true',
        (tester) async {
      final taps = StreamController<String>.broadcast();
      addTearDown(taps.close);

      final app = await pumpAppWithTestRouter(
        tester,
        taps: taps.stream,
        initialUpdate: mandatoryUpdateState(),
      );
      final sub = app.container.listen(shellPanelProvider, (_, _) {});
      addTearDown(sub.close);
      app.container.read(shellPanelProvider.notifier).open(ShellPanel.inbox);
      await tester.pump();

      expect(app.container.read(updateBlockedProvider), isTrue);
      expect(locationOf(app.router), '/home');

      taps.add('/item/42');
      await tester.pumpAndSettle();

      expect(locationOf(app.router), '/home');
      expect(app.container.read(shellPanelProvider), ShellPanel.inbox);
      await tester.pumpWidget(const SizedBox());
    });

    for (final (label, state, expectedPath) in [
      ('SessionSignedOut', const SessionSignedOut(), '/login'),
      ('SessionChoosingProfile', const SessionChoosingProfile(), '/profiles'),
      ('SessionUnreachable', const SessionUnreachable(), '/unreachable'),
    ]) {
      testWidgets('ignores tap during $label and does not replay after sign-in',
          (tester) async {
        final taps = StreamController<String>.broadcast();
        addTearDown(taps.close);

        final app = await pumpAppWithTestRouter(
          tester,
          taps: taps.stream,
          initialSession: state,
        );
        expect(locationOf(app.router), expectedPath);

        taps.add('/item/42?season=s1');
        await tester.pumpAndSettle();
        expect(locationOf(app.router), expectedPath);

        app.session.set(const SessionSignedIn(testUser));
        await tester.pumpAndSettle();
        expect(locationOf(app.router), '/home');
        await tester.pumpWidget(const SizedBox());
      });
    }

    testWidgets(
      'buffers latest tap during SessionStarting and navigates once '
      'SessionSignedIn, closing any open panel',
      (tester) async {
        final taps = StreamController<String>.broadcast();
        addTearDown(taps.close);

        final app = await pumpAppWithTestRouter(
          tester,
          taps: taps.stream,
          initialSession: const SessionStarting(),
        );
        final sub = app.container.listen(shellPanelProvider, (_, _) {});
        addTearDown(sub.close);
        app.container.read(shellPanelProvider.notifier).open(ShellPanel.inbox);
        await tester.pump();
        expect(locationOf(app.router), '/splash');

        taps.add('/item/1');
        await tester.pump();
        taps.add('/item/42?season=s1');
        await tester.pumpAndSettle();
        expect(locationOf(app.router), '/splash');
        expect(app.container.read(shellPanelProvider), ShellPanel.inbox);

        app.session.set(const SessionSignedIn(testUser));
        await tester.pumpAndSettle();

        expect(locationOf(app.router), '/item/42?season=s1');
        expect(app.container.read(shellPanelProvider), ShellPanel.none);
        await tester.pumpWidget(const SizedBox());
      },
    );

    testWidgets(
      'ignores buffered tap from SessionStarting when updateBlockedProvider '
      'is true on SessionSignedIn',
      (tester) async {
        final taps = StreamController<String>.broadcast();
        addTearDown(taps.close);

        final app = await pumpAppWithTestRouter(
          tester,
          taps: taps.stream,
          initialSession: const SessionStarting(),
        );
        final sub = app.container.listen(shellPanelProvider, (_, _) {});
        addTearDown(sub.close);
        app.container.read(shellPanelProvider.notifier).open(ShellPanel.inbox);
        await tester.pump();

        taps.add('/item/42?season=s1');
        await tester.pump();

        app.update.emit(mandatoryUpdateState());
        await tester.pump();
        expect(app.container.read(updateBlockedProvider), isTrue);

        app.session.set(const SessionSignedIn(testUser));
        await tester.pumpAndSettle();

        expect(locationOf(app.router), '/home');
        expect(app.container.read(shellPanelProvider), ShellPanel.inbox);
        await tester.pumpWidget(const SizedBox());
      },
    );

    for (final (label, intermediate, expectedPath) in [
      ('SessionSignedOut', const SessionSignedOut(), '/login'),
      ('SessionChoosingProfile', const SessionChoosingProfile(), '/profiles'),
      ('SessionUnreachable', const SessionUnreachable(), '/unreachable'),
    ]) {
      testWidgets(
        'clears buffered tap when SessionStarting transitions to $label '
        'before SessionSignedIn',
        (tester) async {
          final taps = StreamController<String>.broadcast();
          addTearDown(taps.close);

          final app = await pumpAppWithTestRouter(
            tester,
            taps: taps.stream,
            initialSession: const SessionStarting(),
          );
          expect(locationOf(app.router), '/splash');

          taps.add('/item/42?season=s1');
          await tester.pump();
          expect(locationOf(app.router), '/splash');

          app.session.set(intermediate);
          await tester.pumpAndSettle();
          expect(locationOf(app.router), expectedPath);

          app.session.set(const SessionSignedIn(testUser));
          await tester.pumpAndSettle();
          expect(locationOf(app.router), '/home');
          await tester.pumpWidget(const SizedBox());
        },
      );
    }

    testWidgets('cancels stream subscription when WonderflixApp is disposed',
        (tester) async {
      var listenCount = 0;
      var cancelCount = 0;
      final taps = StreamController<String>.broadcast(
        onListen: () => listenCount++,
        onCancel: () => cancelCount++,
      );
      addTearDown(taps.close);

      await pumpAppWithTestRouter(tester, taps: taps.stream);
      expect(listenCount, 1);
      expect(taps.hasListener, isTrue);

      await tester.pumpWidget(const SizedBox());
      expect(cancelCount, 1);
      expect(taps.hasListener, isFalse);
    });

    for (final (label, platform, tv) in [
      ('windows', HostPlatform.windows, false),
      ('androidTv', HostPlatform.androidTv, true),
    ]) {
      testWidgets('does not subscribe to tap stream on $label', (tester) async {
        var listenCount = 0;
        final taps = StreamController<String>.broadcast(
          onListen: () => listenCount++,
        );
        addTearDown(taps.close);

        final app = await pumpAppWithTestRouter(
          tester,
          taps: taps.stream,
          platform: platform,
          tv: tv,
        );
        expect(listenCount, 0);
        expect(taps.hasListener, isFalse);

        taps.add('/item/42');
        await tester.pumpAndSettle();
        expect(locationOf(app.router), '/home');
        await tester.pumpWidget(const SizedBox());
      });
    }
  });

  group('AppShell fcmTokenSyncProvider wiring', () {
    testWidgets(
      'calls consumePendingToken on Android with active user and stored FCM key',
      (tester) async {
        await prefs.setString(_fcmKey, 'fcm-token-1');
        final web = FakeWebPush(isFcm: true);
        addTearDown(web.tokenController.close);

        await pumpApp(
          tester,
          const AppShell(location: '/home', child: SizedBox()),
          overrides: [
            hostPlatformProvider.overrideWithValue(HostPlatform.android),
            androidTvProvider.overrideWithValue(false),
            deviceKindProvider.overrideWithValue(DeviceKind.phone),
            sharedPreferencesProvider.overrideWithValue(prefs),
            sessionControllerProvider.overrideWith(
              () => FakeSessionController(const SessionSignedIn(testUser)),
            ),
            profilesProvider.overrideWith(
              () => FixedProfiles(const ProfilesState(activeUserId: 'u1')),
            ),
            webPushProvider.overrideWithValue(web),
            notificationsApiProvider.overrideWithValue(FakeNotificationsApi()),
            watchPartyDirectoryProvider
                .overrideWith(FakeWatchPartyDirectory.new),
            syncPlayApiProvider.overrideWithValue(FakeSyncPlayApi()),
            ...socialTestOverrides(
              FakeSocialApi(),
              features: const SocialFeatures(push: true, fcmPush: true),
              session: false,
            ),
          ],
        );
        await tester.pump();
        await tester.pump();

        expect(web.consumePendingCalls, 1);
      },
    );

    for (final (label, platform, tv) in [
      ('windows', HostPlatform.windows, false),
      ('androidTv', HostPlatform.androidTv, true),
    ]) {
      testWidgets('does not call consumePendingToken on $label',
          (tester) async {
        await prefs.setString(_fcmKey, 'fcm-token-1');
        final spy = _SpyWebPush(createWebPush(platform: platform));

        await pumpApp(
          tester,
          const AppShell(location: '/home', child: SizedBox()),
          tv: tv,
          overrides: [
            hostPlatformProvider.overrideWithValue(platform),
            androidTvProvider.overrideWithValue(tv),
            deviceKindProvider
                .overrideWithValue(tv ? DeviceKind.tv : DeviceKind.pc),
            sharedPreferencesProvider.overrideWithValue(prefs),
            sessionControllerProvider.overrideWith(
              () => FakeSessionController(const SessionSignedIn(testUser)),
            ),
            profilesProvider.overrideWith(
              () => FixedProfiles(const ProfilesState(activeUserId: 'u1')),
            ),
            webPushProvider.overrideWithValue(spy),
            notificationsApiProvider.overrideWithValue(FakeNotificationsApi()),
            watchPartyDirectoryProvider
                .overrideWith(FakeWatchPartyDirectory.new),
            syncPlayApiProvider.overrideWithValue(FakeSyncPlayApi()),
            ...socialTestOverrides(
              FakeSocialApi(),
              features: const SocialFeatures(push: true, fcmPush: true),
              session: false,
            ),
          ],
        );
        await tester.pump();
        await tester.pump();

        expect(spy.isFcm, isFalse);
        expect(spy.consumePendingCalls, 0);
      });
    }
  });
}
