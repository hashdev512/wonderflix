import 'dart:async';
import 'dart:ui';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:wonderflix/app/router.dart';
import 'package:wonderflix/core/jellyfin/auth_models.dart';
import 'package:wonderflix/core/jellyfin/server_events.dart';
import 'package:wonderflix/core/platform/host_platform.dart';
import 'package:wonderflix/core/social/inbox_models.dart';
import 'package:wonderflix/core/social/notifications_models.dart';
import 'package:wonderflix/core/social/social_api.dart';
import 'package:wonderflix/features/auth/session_controller.dart';
import 'package:wonderflix/features/inbox/desktop_toasts.dart';
import 'package:wonderflix/features/inbox/desktop_toasts_web.dart' as web;
import 'package:wonderflix/features/inbox/inbox_controller.dart';
import 'package:wonderflix/features/inbox/inbox_toaster.dart';
import 'package:wonderflix/features/settings/locale_controller.dart';
import 'package:wonderflix/features/settings/notification_prefs_controller.dart';
import 'package:wonderflix/features/social/social_providers.dart';

import '../../support/fake_session_controller.dart';
import '../../support/notifications_fakes.dart';
import '../../support/social_fakes.dart';

class _FakeToasts implements Toasts {
  final shown = <({
    String title,
    String body,
    void Function() onClick,
    String? route,
    String? tag,
  })>[];

  @override
  void show(
    String title,
    String body,
    void Function() onClick, {
    String? route,
    String? tag,
  }) =>
      shown.add((
        title: title,
        body: body,
        onClick: onClick,
        route: route,
        tag: tag,
      ));
}

/// Ogni lettura della cassetta aspetta il suo cancello: le risposte possono
/// tornare in un ordine diverso da quello delle richieste.
class _GatedSocialApi extends FakeSocialApi {
  final gates = <Completer<void>>[];

  /// Da `true` le letture restano in volo.
  bool holding = false;

  @override
  Future<InboxSnapshot> inbox() async {
    final result = inboxSnapshot;
    if (holding) {
      final gate = Completer<void>();
      gates.add(gate);
      await gate.future;
    }
    return result;
  }
}

class _FakeRouter extends Fake implements GoRouter {
  final went = <String>[];

  @override
  void go(String location, {Object? extra}) => went.add(location);
}

class _FixedLocale extends LocaleController {
  @override
  Locale? build() => const Locale('it');
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late FakeSocialApi api;
  late StreamController<ServerEvent> events;
  late _FakeToasts toasts;
  late _FakeRouter router;

  setUp(() {
    api = FakeSocialApi();
    events = StreamController<ServerEvent>.broadcast();
    addTearDown(events.close);
    toasts = _FakeToasts();
    router = _FakeRouter();
  });

  ProviderContainer container({
    List<NotificationTypePref> prefs = const [],
    HostPlatform platform = HostPlatform.windows,
  }) {
    final c = ProviderContainer.test(
      overrides: [
        ...socialTestOverrides(
          api,
          events: events.stream,
          features: const SocialFeatures(inbox: true, push: true),
        ),
        notificationsApiProvider.overrideWithValue(
          FakeNotificationsApi(types: prefs),
        ),
        hostPlatformProvider.overrideWithValue(platform),
        toastsProvider.overrideWithValue(toasts),
        routerProvider.overrideWithValue(router),
        localeProvider.overrideWith(_FixedLocale.new),
      ],
    );
    c.listen(inboxControllerProvider, (_, _) {});
    c.listen(inboxToasterProvider, (_, _) {});
    return c;
  }

  InboxSnapshot inbox(List<InboxEntry> entries) =>
      InboxSnapshot(entries: entries, unread: entries.length);

  test('arrival_afterInboxChanged_toasts', () async {
    api.inboxSnapshot = inbox([testAnnouncement(id: 'a1', seq: 1)]);
    container();
    await pumpEventQueue();
    expect(toasts.shown, isEmpty);

    api.inboxSnapshot = inbox([
      testInvite(id: 'i2', seq: 2),
      testAnnouncement(id: 'a1', seq: 1),
    ]);
    events.add(inboxChangedReceived());
    await pumpEventQueue();
    expect(toasts.shown.map((t) => t.title), [
      startsWith(testInvite().fromName),
    ]);
  });

  test('firstLoad_noToast', () async {
    api.inboxSnapshot = inbox([
      testInvite(id: 'i2', seq: 2),
      testAnnouncement(id: 'a1', seq: 1),
    ]);
    container();
    await pumpEventQueue();
    expect(toasts.shown, isEmpty);
  });

  test('reconnectReload_noToast, anche con 5 voci nuove', () async {
    api.inboxSnapshot = inbox([testAnnouncement(id: 'a0', seq: 1)]);
    container();
    await pumpEventQueue();

    api.inboxSnapshot = inbox([
      for (var seq = 2; seq <= 6; seq++)
        testAnnouncement(id: 'a$seq', seq: seq),
      testAnnouncement(id: 'a0', seq: 1),
    ]);
    events.add(const ServerConnected(true));
    await pumpEventQueue();
    expect(toasts.shown, isEmpty);

    // Dopo la riconnessione le voci viste non suonano più.
    events.add(inboxChangedReceived());
    await pumpEventQueue();
    expect(toasts.shown, isEmpty);
  });

  test('profilo cambiato: le voci del nuovo profilo non suonano', () async {
    api.inboxSnapshot = inbox([testAnnouncement(id: 'a1', seq: 1)]);
    final c = container();
    await pumpEventQueue();

    // Il primo caricamento del nuovo profilo non riesce: la prima lettura
    // riuscita, anche se nata da un InboxChanged, fissa solo il massimo.
    api.nextFailure = SocialFailure.network;
    (c.read(sessionControllerProvider.notifier) as FakeSessionController).set(
      const SessionSignedIn(JellyfinUser(id: 'u2', name: 'Bea')),
    );
    await pumpEventQueue();
    api.inboxSnapshot = inbox([testAnnouncement(id: 'b9', seq: 9)]);
    events.add(inboxChangedReceived());
    await pumpEventQueue();
    expect(toasts.shown, isEmpty);
  });

  test('disabledType_noToast', () async {
    api.inboxSnapshot = inbox([testAnnouncement(id: 'a1', seq: 1)]);
    container(
      prefs: const [
        NotificationTypePref(type: 'Invite', enabled: false),
        NotificationTypePref(type: 'Announcement', enabled: true),
      ],
    );
    await pumpEventQueue();

    api.inboxSnapshot = inbox([
      testInvite(id: 'i3', seq: 3),
      testAnnouncement(id: 'a2', seq: 2),
      testAnnouncement(id: 'a1', seq: 1),
    ]);
    events.add(inboxChangedReceived());
    await pumpEventQueue();
    expect(toasts.shown.map((t) => t.title), ['Annuncio']);
  });

  test('voce aggiornata (stesso Id, seq più alto): niente notifica', () async {
    api.inboxSnapshot = inbox([testInvite(id: 'i1', seq: 1)]);
    container();
    await pumpEventQueue();

    api.inboxSnapshot = inbox([testInvite(id: 'i1', seq: 2)]);
    events.add(inboxChangedReceived());
    await pumpEventQueue();
    expect(toasts.shown, isEmpty);
  });

  test(
    'promemoria del contatto riscritto con un Id nuovo: niente notifica',
    () async {
      api.inboxSnapshot = inbox([testContactReminder(id: 'c1', seq: 1)]);
      container();
      await pumpEventQueue();

      api.inboxSnapshot = inbox([testContactReminder(id: 'c2', seq: 2)]);
      events.add(inboxChangedReceived());
      await pumpEventQueue();
      expect(toasts.shown, isEmpty);
    },
  );

  test('voce di una richiesta sostituita (Id nuovo, stessa richiesta): niente '
      "notifica; un'altra richiesta sì", () async {
    RequestAvailableEntry request(String id, int seq, int requestId) =>
        RequestAvailableEntry(
          id: id,
          seq: seq,
          createdAt: DateTime.utc(2026, 10, 5),
          read: false,
          title: 'Dune (2021)',
          requestId: requestId,
        );
    api.inboxSnapshot = inbox([request('r1', 1, 7)]);
    container();
    await pumpEventQueue();

    api.inboxSnapshot = inbox([request('r3', 3, 8), request('r2', 2, 7)]);
    events.add(inboxChangedReceived());
    await pumpEventQueue();
    expect(toasts.shown, hasLength(1));
  });

  test(
    'riconnessione e InboxChanged insieme, con 5 voci nuove: niente notifica',
    () async {
      api.inboxSnapshot = inbox([testAnnouncement(id: 'a0', seq: 1)]);
      container();
      await pumpEventQueue();

      api.inboxSnapshot = inbox([
        for (var seq = 2; seq <= 6; seq++)
          testAnnouncement(id: 'a$seq', seq: seq),
        testAnnouncement(id: 'a0', seq: 1),
      ]);
      // Le due letture sono in volo insieme.
      final gate = api.inboxGate = Completer<void>();
      events
        ..add(const ServerConnected(true))
        ..add(inboxChangedReceived());
      await pumpEventQueue();
      gate.complete();
      await pumpEventQueue();
      expect(toasts.shown, isEmpty);
    },
  );

  test('riconnessione e InboxChanged insieme, la risposta del secondo torna '
      'prima: niente notifica', () async {
    final gated = api = _GatedSocialApi();
    gated.inboxSnapshot = inbox([testAnnouncement(id: 'a0', seq: 1)]);
    container();
    await pumpEventQueue();

    gated
      ..holding = true
      ..inboxSnapshot = inbox([
        for (var seq = 2; seq <= 6; seq++)
          testAnnouncement(id: 'a$seq', seq: seq),
        testAnnouncement(id: 'a0', seq: 1),
      ]);
    events
      ..add(const ServerConnected(true))
      ..add(inboxChangedReceived());
    await pumpEventQueue();
    expect(gated.gates, hasLength(2));
    gated.gates[1].complete();
    await pumpEventQueue();
    gated.gates[0].complete();
    await pumpEventQueue();
    expect(toasts.shown, isEmpty);
  });

  test('InboxChanged e poi riconnessione insieme: niente notifica', () async {
    api.inboxSnapshot = inbox([testAnnouncement(id: 'a0', seq: 1)]);
    container();
    await pumpEventQueue();

    api.inboxSnapshot = inbox([
      testAnnouncement(id: 'a2', seq: 2),
      testAnnouncement(id: 'a0', seq: 1),
    ]);
    // Le due letture sono in volo insieme.
    final gate = api.inboxGate = Completer<void>();
    events
      ..add(inboxChangedReceived())
      ..add(const ServerConnected(true));
    await pumpEventQueue();
    gate.complete();
    await pumpEventQueue();
    expect(toasts.shown, isEmpty);
  });

  test('click_focusesWindowAndGoesToRoute', () async {
    final calls = <String>[];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel('window_manager'), (
          call,
        ) async {
          calls.add(call.method);
          return call.method == 'isMinimized' ? false : null;
        });
    addTearDown(
      () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
            const MethodChannel('window_manager'),
            null,
          ),
    );
    api.inboxSnapshot = inbox(const []);
    container(platform: HostPlatform.windows);
    await pumpEventQueue();

    api.inboxSnapshot = inbox([testAnnouncement(id: 'a1', seq: 1)]);
    events.add(inboxChangedReceived());
    await pumpEventQueue();
    final announcementToast = toasts.shown.single;
    expect(announcementToast.route, '/inbox');
    expect(announcementToast.tag, 'a1');
    announcementToast.onClick();
    await pumpEventQueue();
    expect(calls, containsAllInOrder(['show', 'focus']));
    expect(router.went, ['/inbox']);

    api.inboxSnapshot = inbox([
      testRequestAvailable(id: 'r1', seq: 2, itemId: 'm42'),
      testAnnouncement(id: 'a1', seq: 1),
    ]);
    events.add(inboxChangedReceived());
    await pumpEventQueue();
    final requestToast = toasts.shown.last;
    expect(requestToast.route, '/item/m42');
    expect(requestToast.tag, 'r1');
    requestToast.onClick();
    await pumpEventQueue();
    expect(router.went, ['/inbox', '/item/m42']);
  });

  test('android_click_goesToRouteWithoutWindowManager', () async {
    final calls = <String>[];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel('window_manager'), (
          call,
        ) async {
          calls.add(call.method);
          return null;
        });
    addTearDown(
      () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
            const MethodChannel('window_manager'),
            null,
          ),
    );
    api.inboxSnapshot = inbox(const []);
    container(platform: HostPlatform.android);
    await pumpEventQueue();

    api.inboxSnapshot = inbox([
      testMatchInviteEntry(id: 'mi1', seq: 1, roomId: 'room-7'),
    ]);
    events.add(inboxChangedReceived());
    await pumpEventQueue();
    final toast = toasts.shown.single;
    expect(toast.route, '/match/room-7');
    expect(toast.tag, 'mi1');
    toast.onClick();
    await pumpEventQueue();
    expect(calls, isEmpty);
    expect(router.went, ['/match/room-7']);
  });

  test('web_noToasts', () {
    // Lo stub del sito non fa niente, nemmeno chiamare il tocco.
    var clicked = false;
    final noToasts = web.createToasts(platform: HostPlatform.web);
    noToasts.show('t', 'b', () => clicked = true);
    noToasts.show('t', 'b', () => clicked = true, route: '/inbox', tag: 'a1');
    expect(clicked, isFalse);
  });
}
