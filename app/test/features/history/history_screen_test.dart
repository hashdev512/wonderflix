import 'dart:async';

import 'package:clock/clock.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:wonderflix/app/app_shell.dart';
import 'package:wonderflix/app/page_transitions.dart';
import 'package:wonderflix/app/tv_shell.dart';
import 'package:wonderflix/core/history/history_api.dart';
import 'package:wonderflix/core/history/history_models.dart';
import 'package:wonderflix/core/jellyfin/item_models.dart';
import 'package:wonderflix/features/auth/session_controller.dart';
import 'package:wonderflix/features/history/history_logic.dart';
import 'package:wonderflix/features/history/history_providers.dart';
import 'package:wonderflix/features/history/history_screen.dart';
import 'package:wonderflix/features/library/library_providers.dart';
import 'package:wonderflix/features/social/social_providers.dart';
import 'package:wonderflix/features/watch_party/watch_party_directory.dart';
import 'package:wonderflix/features/watch_party/watch_party_providers.dart';
import 'package:wonderflix/ui/tv_focusable.dart';

import '../../support/avatar_fakes.dart';
import '../../support/fake_session_controller.dart';
import '../../support/library_fakes.dart';
import '../../support/pump_app.dart';
import '../../support/social_fakes.dart';
import '../../support/test_data.dart';
import '../../support/watch_party_fakes.dart';

final _now = DateTime(2026, 12, 19, 20, 0);

class _FakeHistoryApi implements HistoryApi {
  _FakeHistoryApi({
    List<WatchHistoryEntry> entries = const [],
    int? totalCount,
  }) : _entries = entries,
       _totalCount = totalCount;

  final List<WatchHistoryEntry> _entries;
  final int? _totalCount;

  final fetchCalls = <({int startIndex, int limit, HistoryKind? kind})>[];
  final deletedEntries = <String>[];
  final deletedItems = <String>[];

  Future<WatchHistoryPage> Function({
    required int startIndex,
    required int limit,
    HistoryKind? kind,
  })? onFetch;

  Future<void> Function(String entryId)? onDeleteEntry;
  Future<void> Function(String itemId)? onDeleteItem;

  @override
  Future<WatchHistoryPage> fetch({
    int startIndex = 0,
    int limit = 500,
    HistoryKind? kind,
  }) async {
    fetchCalls.add((startIndex: startIndex, limit: limit, kind: kind));
    final custom = onFetch;
    if (custom != null) {
      return custom(startIndex: startIndex, limit: limit, kind: kind);
    }
    final filtered = kind == null
        ? _entries
        : _entries.where((e) => e.kind == kind).toList();
    final slice = filtered.skip(startIndex).take(limit).toList();
    return WatchHistoryPage(
      entries: slice,
      totalCount: _totalCount ?? filtered.length,
      fromPlugin: true,
    );
  }

  @override
  Future<void> deleteEntry(String entryId) async {
    deletedEntries.add(entryId);
    final custom = onDeleteEntry;
    if (custom != null) return custom(entryId);
  }

  @override
  Future<void> deleteItemHistory(String itemId) async {
    deletedItems.add(itemId);
    final custom = onDeleteItem;
    if (custom != null) return custom(itemId);
  }
}

class _ControllableLibraryApi extends FakeLibraryApi {
  Future<UserItemData> Function(String userId, String itemId, bool played)?
  onSetPlayed;

  @override
  Future<UserItemData> setPlayed(
    String userId,
    String itemId, {
    required bool played,
  }) {
    final custom = onSetPlayed;
    if (custom != null) {
      playedCalls.add((itemId, played));
      return custom(userId, itemId, played);
    }
    return super.setPlayed(userId, itemId, played: played);
  }
}

List<WatchHistoryEntry> _sampleEntries() => [
  WatchHistoryEntry(
    entryId: 'e-today',
    itemId: 'm-today',
    kind: HistoryKind.movie,
    title: 'Dune: Parte Due',
    productionYear: 2024,
    runtimeTicks: const Duration(hours: 2, minutes: 46).inMicroseconds * 10,
    watchedAt: DateTime(2026, 12, 19, 18, 30),
    playCount: 3,
    source: HistorySource.log,
    isPlayed: true,
    primaryImageTag: 'p-m-today',
    backdropItemId: 'm-today',
    backdropImageTag: 'b-m-today',
  ),
  WatchHistoryEntry(
    entryId: 'e-yesterday',
    itemId: 'ep-yesterday',
    kind: HistoryKind.episode,
    title: 'La scatola',
    seriesId: 's-1',
    seriesName: 'Severance',
    seasonId: 'season-1',
    seasonNumber: 1,
    episodeNumber: 5,
    runtimeTicks: const Duration(minutes: 52).inMicroseconds * 10,
    watchedAt: DateTime(2026, 12, 18, 21, 15),
    playCount: 1,
    source: HistorySource.log,
    isPlayed: true,
    primaryImageTag: 'p-ep-yesterday',
    seriesPrimaryImageTag: 'p-s-1',
    backdropItemId: 's-1',
    backdropImageTag: 'b-s-1',
  ),
  WatchHistoryEntry(
    itemId: 'm-week',
    kind: HistoryKind.movie,
    title: 'Arrival',
    productionYear: 2016,
    runtimeTicks: const Duration(hours: 1, minutes: 56).inMicroseconds * 10,
    watchedAt: DateTime(2026, 12, 15, 22, 0),
    playCount: 1,
    source: HistorySource.jellyfin,
    isPlayed: true,
    primaryImageTag: 'p-m-week',
  ),
  WatchHistoryEntry(
    entryId: 'e-nov',
    itemId: 'm-nov',
    kind: HistoryKind.movie,
    title: 'Interstellar',
    productionYear: 2014,
    runtimeTicks: const Duration(hours: 2, minutes: 49).inMicroseconds * 10,
    watchedAt: DateTime(2026, 11, 20, 20, 45),
    playCount: 1,
    source: HistorySource.log,
    isPlayed: true,
    primaryImageTag: 'p-m-nov',
  ),
  WatchHistoryEntry(
    entryId: 'e-unplayed',
    itemId: 'ep-unplayed',
    kind: HistoryKind.episode,
    title: 'Vecchio log',
    seriesId: 's-2',
    seriesName: 'Dark',
    seasonId: 'season-2',
    seasonNumber: 2,
    episodeNumber: 3,
    watchedAt: null,
    playCount: 1,
    source: HistorySource.log,
    isPlayed: false,
  ),
];

GoRouter _historyRouter({
  String initialLocation = '/history',
  bool tv = false,
}) {
  GoRoute simple(String path) => GoRoute(
    path: path,
    pageBuilder: (context, state) => shellPage(
      context,
      state,
      Center(child: Text('page ${state.uri}')),
      underBar: true,
    ),
  );
  return GoRouter(
    initialLocation: initialLocation,
    routes: [
      ShellRoute(
        builder: (context, state, child) => tv
            ? TvShell(onTonight: () {}, onExit: () {}, child: child)
            : AppShell(location: state.uri.path, child: child),
        routes: [
          simple('/home'),
          simple('/movies'),
          simple('/series'),
          simple('/mylist'),
          simple('/requests'),
          simple('/search'),
          simple('/settings'),
          simple('/item/:id'),
          GoRoute(
            path: '/history',
            pageBuilder: (context, state) => shellPage(
              context,
              state,
              HistoryScreen(
                key: const ValueKey('history'),
                tab: HistoryTab.parse(state.uri.queryParameters['kind']),
                month: HistoryMonth.parse(state.uri.queryParameters['month']),
              ),
              underBar: false,
            ),
          ),
        ],
      ),
    ],
  );
}

Future<GoRouter> _pumpHistory(
  WidgetTester tester, {
  required _FakeHistoryApi historyApi,
  _ControllableLibraryApi? libraryApi,
  bool watchHistoryPlugin = true,
  bool requestsAvailable = true,
  Size size = const Size(1440, 900),
  bool touch = false,
  bool tv = false,
  String initialLocation = '/history',
  List<String>? capturedImageUrls,
}) async {
  final lib = libraryApi ?? _ControllableLibraryApi();
  final router = _historyRouter(initialLocation: initialLocation, tv: tv);
  await pumpAppRouter(
    tester,
    router,
    surfaceSize: size,
    touch: touch,
    tv: tv,
    overrides: [
      sessionControllerProvider.overrideWith(
        () => FakeSessionController(const SessionSignedIn(testUser)),
      ),
      currentUserIdProvider.overrideWithValue(testUser.id),
      libraryApiProvider.overrideWithValue(lib),
      historyApiProvider.overrideWithValue(historyApi),
      socialAvailabilityProvider.overrideWith(
        () => FakeSocialAvailability(
          SocialFeatures(
            requests: requestsAvailable,
            watchHistory: watchHistoryPlugin,
          ),
        ),
      ),
      watchPartyDirectoryProvider.overrideWith(FakeWatchPartyDirectory.new),
      syncPlayApiProvider.overrideWithValue(FakeSyncPlayApi()),
      watchPartyEventsProvider.overrideWithValue(const Stream.empty()),
      if (capturedImageUrls != null) captureImageUrls(capturedImageUrls),
    ],
  );
  await tester.pumpAndSettle();
  return router;
}

void main() {
  testWidgets('groups entries by day, week, month, and undated with S01E05 labels', (
    tester,
  ) => withClock(Clock.fixed(_now), () async {
    final urls = <String>[];
    await _pumpHistory(
      tester,
      historyApi: _FakeHistoryApi(entries: _sampleEntries()),
      capturedImageUrls: urls,
    );

    expect(find.text('CRONOLOGIA'), findsOneWidget);
    expect(find.text('Oggi'), findsOneWidget);
    expect(find.text('Dune: Parte Due'), findsOneWidget);
    expect(find.text('Visto 3 volte'), findsOneWidget);
    expect(find.text('Ieri'), findsOneWidget);
    expect(find.text('Severance'), findsOneWidget);
    expect(find.text('S01E05 · La scatola'), findsOneWidget);
    expect(find.text('Questa settimana'), findsOneWidget);
    expect(find.text('Arrival'), findsOneWidget);
    expect(find.text('Novembre 2026'), findsOneWidget);

    await tester.scrollUntilVisible(
      find.text('Data non disponibile'),
      300,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();
    expect(find.text('Interstellar'), findsOneWidget);
    expect(find.text('Senza data'), findsOneWidget);
    expect(find.text('Dark'), findsOneWidget);
    expect(find.text('S02E03 · Vecchio log'), findsOneWidget);
    expect(find.text('Data non disponibile'), findsOneWidget);

    expect(
      urls,
      contains(
        'https://media.example.com/Items/m-today/Images/Backdrop/0?tag=b-m-today&maxWidth=1920&quality=90',
      ),
    );
  }));

  testWidgets('switches tabs between All, Movies, and Series', (
    tester,
  ) => withClock(Clock.fixed(_now), () async {
    final router = await _pumpHistory(
      tester,
      historyApi: _FakeHistoryApi(entries: _sampleEntries()),
    );

    await tester.tap(find.byKey(const ValueKey('history-tab-movies')));
    await tester.pumpAndSettle();
    expect(router.state.uri.toString(), '/history?kind=movies');
    expect(find.text('Dune: Parte Due'), findsOneWidget);
    expect(find.text('Severance'), findsNothing);

    await tester.tap(find.byKey(const ValueKey('history-tab-series')));
    await tester.pumpAndSettle();
    expect(router.state.uri.toString(), '/history?kind=series');
    expect(find.text('Severance'), findsOneWidget);
    expect(find.text('Dune: Parte Due'), findsNothing);

    await tester.tap(find.byKey(const ValueKey('history-tab-all')));
    await tester.pumpAndSettle();
    expect(router.state.uri.toString(), '/history');
    expect(find.text('Dune: Parte Due'), findsOneWidget);
    expect(find.text('Severance'), findsOneWidget);
  }));

  testWidgets('filters by month and search and clears filters', (
    tester,
  ) => withClock(Clock.fixed(_now), () async {
    final router = await _pumpHistory(
      tester,
      historyApi: _FakeHistoryApi(entries: _sampleEntries()),
    );

    // Filter by November 2026 via DropdownButton.
    await tester.tap(find.byKey(const ValueKey('history-month-picker')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Mese: Novembre 2026').last);
    await tester.pumpAndSettle();
    expect(router.state.uri.toString(), '/history?month=2026-11');
    expect(find.text('Interstellar'), findsOneWidget);
    expect(find.text('Dune: Parte Due'), findsNothing);

    // Search with no matches shows no-results state.
    await tester.enterText(
      find.byKey(const ValueKey('history-search')),
      'non-existent-title',
    );
    await tester.pumpAndSettle();
    expect(find.text('Nessun risultato con questi filtri.'), findsOneWidget);

    // Clear filters restores everything.
    await tester.tap(find.byKey(const ValueKey('history-clear-filters')));
    await tester.pumpAndSettle();
    expect(router.state.uri.toString(), '/history');
    expect(find.text('Dune: Parte Due'), findsOneWidget);
    await tester.scrollUntilVisible(
      find.text('Interstellar'),
      300,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();
    expect(find.text('Interstellar'), findsOneWidget);
  }));

  testWidgets('search matches episode code S01E05', (
    tester,
  ) => withClock(Clock.fixed(_now), () async {
    await _pumpHistory(
      tester,
      historyApi: _FakeHistoryApi(entries: _sampleEntries()),
    );

    await tester.enterText(
      find.byKey(const ValueKey('history-search')),
      's01e05',
    );
    await tester.pumpAndSettle();
    expect(find.text('Severance'), findsOneWidget);
    expect(find.text('Dune: Parte Due'), findsNothing);
  }));

  testWidgets('shows empty states for empty history and empty tab', (
    tester,
  ) => withClock(Clock.fixed(_now), () async {
    await _pumpHistory(tester, historyApi: _FakeHistoryApi(entries: const []));
    expect(
      find.text('Non hai ancora guardato nessun film o episodio.'),
      findsOneWidget,
    );
    expect(find.text('Vai ai film'), findsOneWidget);
    expect(find.text('Vai alle serie'), findsOneWidget);
  }));

  testWidgets('shows empty tab state when only movies exist on Series tab', (
    tester,
  ) => withClock(Clock.fixed(_now), () async {
    await _pumpHistory(
      tester,
      initialLocation: '/history?kind=series',
      historyApi: _FakeHistoryApi(
        entries: [
          WatchHistoryEntry(
            itemId: 'm1',
            kind: HistoryKind.movie,
            title: 'Solo film',
            watchedAt: DateTime(2026, 12, 19, 10, 0),
          ),
        ],
      ),
    );
    expect(find.text('Nessun episodio nella cronologia.'), findsOneWidget);
    expect(find.text('Vai alle serie'), findsOneWidget);
  }));

  testWidgets('mark as unwatched removes optimistically and calls API', (
    tester,
  ) => withClock(Clock.fixed(_now), () async {
    final gate = Completer<UserItemData>();
    final lib = _ControllableLibraryApi()
      ..onSetPlayed = (_, _, _) => gate.future;
    final api = _FakeHistoryApi(entries: [_sampleEntries().first]);

    await _pumpHistory(tester, historyApi: api, libraryApi: lib);
    expect(find.text('Dune: Parte Due'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('history-action-log:e-today')));
    await tester.pump();

    // Removed immediately before API completes.
    expect(find.text('Dune: Parte Due'), findsNothing);
    expect(lib.playedCalls, [('m-today', false)]);

    gate.complete(const UserItemData(played: false));
    await tester.pumpAndSettle();

    expect(api.deletedItems, ['m-today']);
    expect(find.text('Segnato come non visto'), findsOneWidget);
  }));

  testWidgets('mark as unwatched rolls back and shows error snackbar on failure', (
    tester,
  ) => withClock(Clock.fixed(_now), () async {
    final gate = Completer<UserItemData>();
    final lib = _ControllableLibraryApi()
      ..onSetPlayed = (_, _, _) => gate.future;
    final api = _FakeHistoryApi(entries: [_sampleEntries().first]);

    await _pumpHistory(tester, historyApi: api, libraryApi: lib);

    await tester.tap(find.byKey(const ValueKey('history-action-log:e-today')));
    await tester.pump();
    expect(find.text('Dune: Parte Due'), findsNothing);

    gate.completeError(Exception('boom'));
    await tester.pumpAndSettle();

    // Restored after failure with error feedback.
    expect(find.text('Dune: Parte Due'), findsOneWidget);
    expect(find.text('Impossibile aggiornare la cronologia'), findsOneWidget);
  }));

  testWidgets('non-played log entry shows delete action and removes entry', (
    tester,
  ) => withClock(Clock.fixed(_now), () async {
    final api = _FakeHistoryApi(entries: [_sampleEntries().last]);

    await _pumpHistory(tester, historyApi: api);
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('history-action-log:e-unplayed')),
        matching: find.byIcon(LucideIcons.trash2),
      ),
      findsOneWidget,
    );

    await tester.tap(
      find.byKey(const ValueKey('history-action-log:e-unplayed')),
    );
    await tester.pumpAndSettle();

    expect(api.deletedEntries, ['e-unplayed']);
    expect(find.text('Dark'), findsNothing);
    expect(find.text('Rimosso dalla cronologia'), findsOneWidget);
  }));

  testWidgets('load more appends additional history entries', (
    tester,
  ) => withClock(Clock.fixed(_now), () async {
    final first = _sampleEntries().take(1).toList();
    final second = _sampleEntries().skip(1).take(1).toList();
    final api = _FakeHistoryApi(entries: first, totalCount: 2)
      ..onFetch = ({required startIndex, required limit, kind}) async {
        if (startIndex == 0) {
          return WatchHistoryPage(
            entries: first,
            totalCount: 2,
            fromPlugin: true,
          );
        }
        return WatchHistoryPage(
          entries: second,
          totalCount: 2,
          fromPlugin: true,
        );
      };

    await _pumpHistory(tester, historyApi: api);
    expect(find.text('Dune: Parte Due'), findsOneWidget);
    expect(find.text('Severance'), findsNothing);

    await tester.tap(find.byKey(const ValueKey('history-load-more')));
    await tester.pumpAndSettle();

    expect(find.text('Severance'), findsOneWidget);
    expect(find.byKey(const ValueKey('history-load-more')), findsNothing);
  }));

  testWidgets('compact mobile layout renders search and has no overflow', (
    tester,
  ) => withClock(Clock.fixed(_now), () async {
    await _pumpHistory(
      tester,
      size: const Size(390, 844),
      touch: true,
      historyApi: _FakeHistoryApi(entries: _sampleEntries()),
    );

    expect(tester.takeException(), isNull);
    expect(find.byKey(const ValueKey('history-search')), findsOneWidget);
    expect(find.text('Dune: Parte Due'), findsOneWidget);
    expect(find.text('Severance'), findsOneWidget);
  }));

  testWidgets('TV layout hides search, renders TvFocusable rows, and activates action via D-pad', (
    tester,
  ) => withClock(Clock.fixed(_now), () async {
    final lib = _ControllableLibraryApi();
    final api = _FakeHistoryApi(entries: [_sampleEntries().first]);

    await _pumpHistory(
      tester,
      size: const Size(960, 540),
      tv: true,
      historyApi: api,
      libraryApi: lib,
    );

    expect(find.byKey(const ValueKey('history-search')), findsNothing);
    expect(find.byType(TvFocusable), findsWidgets);

    // First row autofocuses on TV; Right moves to action button; OK triggers unwatched.
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    await tester.pumpAndSettle();

    expect(lib.playedCalls, [('m-today', false)]);
    expect(api.deletedItems, ['m-today']);
  }));

  testWidgets('navigation entries work in Desktop UserMenu, Mobile More sheet, and TV Sidebar', (
    tester,
  ) => withClock(Clock.fixed(_now), () async {
    final api = _FakeHistoryApi(entries: _sampleEntries());

    // Desktop UserMenu.
    final desktopRouter = await _pumpHistory(
      tester,
      initialLocation: '/home',
      historyApi: api,
    );
    await tester.tap(find.byKey(const Key('user-menu')));
    await tester.pumpAndSettle();
    expect(find.text('Cronologia'), findsOneWidget);
    await tester.tap(find.text('Cronologia'));
    await tester.pumpAndSettle();
    expect(desktopRouter.state.uri.path, '/history');

    // Mobile More sheet.
    final mobileRouter = await _pumpHistory(
      tester,
      initialLocation: '/home',
      size: const Size(390, 844),
      touch: true,
      historyApi: api,
    );
    await tester.tap(find.byKey(const Key('bottom-nav-/more')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('more-/history')), findsOneWidget);
    await tester.tap(find.byKey(const Key('more-/history')));
    await tester.pumpAndSettle();
    expect(mobileRouter.state.uri.path, '/history');

    // TV Sidebar.
    final tvRouter = await _pumpHistory(
      tester,
      initialLocation: '/home',
      size: const Size(960, 540),
      tv: true,
      historyApi: api,
    );
    final historyNav = find.byKey(const Key('tv-nav-/history'));
    expect(historyNav, findsOneWidget);
    expect(
      tester.getTopLeft(historyNav).dy,
      greaterThan(tester.getTopLeft(find.byKey(const Key('tv-nav-/mylist'))).dy),
    );
    expect(
      tester.getTopLeft(historyNav).dy,
      lessThan(tester.getTopLeft(find.byKey(const Key('tv-nav-/requests'))).dy),
    );
    Focus.of(tester.element(historyNav)).requestFocus();
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    await tester.pumpAndSettle();
    expect(tvRouter.state.uri.path, '/history');
  }));
}
