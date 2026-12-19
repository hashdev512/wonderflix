import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:wonderflix/core/history/history_api.dart';
import 'package:wonderflix/core/history/history_models.dart';
import 'package:wonderflix/core/jellyfin/jellyfin_http.dart';
import 'package:wonderflix/core/social/social_api.dart';
import 'package:wonderflix/features/auth/session_controller.dart';
import 'package:wonderflix/features/history/history_providers.dart';
import 'package:wonderflix/features/library/library_providers.dart';
import 'package:wonderflix/features/library/user_data.dart';
import 'package:wonderflix/features/social/social_providers.dart';

import '../../support/fake_adapter.dart';
import '../../support/fake_session_controller.dart';
import '../../support/library_fakes.dart';
import '../../support/social_fakes.dart';
import '../../support/test_data.dart';

class _FakeHistoryApi extends HistoryApi {
  _FakeHistoryApi()
      : super(JellyfinHttp(
          baseUrl: testServerUrl,
          clientInfo: testClientInfo,
          adapter: FakeAdapter((_) => const FakeResponse(204)),
        ));

  final fetchCalls = <(int startIndex, int limit, HistoryKind? kind)>[];
  final deletedEntries = <String>[];
  final deletedItems = <String>[];

  WatchHistoryPage Function(int startIndex, int limit, HistoryKind? kind)
      onFetch = (startIndex, limit, kind) =>
          const WatchHistoryPage(entries: [], totalCount: 0, fromPlugin: true);
  Object? fetchError;
  Object? deleteItemError;

  @override
  Future<WatchHistoryPage> fetch({
    int startIndex = 0,
    int limit = 500,
    HistoryKind? kind,
  }) async {
    fetchCalls.add((startIndex, limit, kind));
    if (fetchError != null) throw fetchError!;
    return onFetch(startIndex, limit, kind);
  }

  @override
  Future<void> deleteEntry(String entryId) async {
    deletedEntries.add(entryId);
  }

  @override
  Future<void> deleteItemHistory(String itemId) async {
    deletedItems.add(itemId);
    if (deleteItemError != null) throw deleteItemError!;
  }
}

class _DelayedSocialAvailability extends SocialAvailability {
  _DelayedSocialAvailability(this.completer);

  final Completer<SocialFeatures> completer;

  @override
  SocialFeatures build() => SocialFeatures.unknown;

  @override
  Future<void> refresh() async {}

  @override
  Future<SocialFeatures> whenKnown(Duration timeout) async {
    final resolved = await completer.future;
    state = resolved;
    return resolved;
  }
}

void main() {
  late _FakeHistoryApi historyApi;
  late FakeLibraryApi libraryApi;

  setUp(() {
    historyApi = _FakeHistoryApi();
    libraryApi = FakeLibraryApi();
  });

  test('uses plugin history when watchHistory feature is enabled', () async {
    historyApi.onFetch = (_, _, _) => const WatchHistoryPage(
          entries: [
            WatchHistoryEntry(
              entryId: 'ent-1',
              itemId: 'm1',
              kind: HistoryKind.movie,
              title: 'Arrival',
              source: HistorySource.log,
            ),
          ],
          totalCount: 1,
          fromPlugin: true,
        );

    final c = ProviderContainer.test(overrides: [
      sessionControllerProvider
          .overrideWith(() => FakeSessionController(const SessionSignedIn(testUser))),
      socialAvailabilityProvider.overrideWith(
          () => FakeSocialAvailability(const SocialFeatures(watchHistory: true))),
      historyApiProvider.overrideWithValue(historyApi),
      libraryApiProvider.overrideWithValue(libraryApi),
    ]);

    final page = await c.read(watchHistoryProvider.future);
    expect(page.fromPlugin, isTrue);
    expect(page.entries.single.itemId, 'm1');
    expect(historyApi.fetchCalls, [(0, watchHistoryPageSize, null)]);
    expect(libraryApi.playedHistoryCalls, isEmpty);
  });

  test('falls back to Jellyfin when plugin returns unavailable (404)', () async {
    historyApi.fetchError = const SocialException(SocialFailure.unavailable);
    libraryApi.playedHistoryItems = [
      testItem(id: 'm2', name: 'Dune', played: true),
    ];

    final c = ProviderContainer.test(overrides: [
      sessionControllerProvider
          .overrideWith(() => FakeSessionController(const SessionSignedIn(testUser))),
      socialAvailabilityProvider.overrideWith(
          () => FakeSocialAvailability(const SocialFeatures(watchHistory: true))),
      historyApiProvider.overrideWithValue(historyApi),
      libraryApiProvider.overrideWithValue(libraryApi),
    ]);

    final page = await c.read(watchHistoryProvider.future);
    expect(page.fromPlugin, isFalse);
    expect(page.entries.single.itemId, 'm2');
    expect(historyApi.fetchCalls, hasLength(1));
    expect(libraryApi.playedHistoryCalls, [(0, watchHistoryPageSize)]);
  });

  test('waits for unknown availability before choosing plugin or Jellyfin',
      () async {
    final completer = Completer<SocialFeatures>();
    historyApi.onFetch = (_, _, _) => const WatchHistoryPage(
          entries: [
            WatchHistoryEntry(
              entryId: 'ent-7',
              itemId: 'm7',
              kind: HistoryKind.movie,
              title: 'Interstellar',
              source: HistorySource.log,
            ),
          ],
          totalCount: 1,
          fromPlugin: true,
        );

    final c = ProviderContainer.test(overrides: [
      sessionControllerProvider
          .overrideWith(() => FakeSessionController(const SessionSignedIn(testUser))),
      socialAvailabilityProvider
          .overrideWith(() => _DelayedSocialAvailability(completer)),
      historyApiProvider.overrideWithValue(historyApi),
      libraryApiProvider.overrideWithValue(libraryApi),
    ]);
    c.listen(watchHistoryProvider, (_, _) {});

    await pumpEventQueue();
    expect(historyApi.fetchCalls, isEmpty);
    expect(libraryApi.playedHistoryCalls, isEmpty);

    completer.complete(const SocialFeatures(watchHistory: true));
    await pumpEventQueue();
    final page = await c.read(watchHistoryProvider.future);
    expect(page.fromPlugin, isTrue);
    expect(page.entries.single.itemId, 'm7');
  });

  test('uses Jellyfin directly when watchHistory feature is disabled', () async {
    libraryApi.playedHistoryItems = [
      testItem(id: 'm3', name: 'Memento', played: true),
    ];

    final c = ProviderContainer.test(overrides: [
      sessionControllerProvider
          .overrideWith(() => FakeSessionController(const SessionSignedIn(testUser))),
      socialAvailabilityProvider
          .overrideWith(() => FakeSocialAvailability(SocialFeatures.none)),
      historyApiProvider.overrideWithValue(historyApi),
      libraryApiProvider.overrideWithValue(libraryApi),
    ]);

    final page = await c.read(watchHistoryProvider.future);
    expect(page.fromPlugin, isFalse);
    expect(page.entries.single.title, 'Memento');
    expect(historyApi.fetchCalls, isEmpty);
    expect(libraryApi.playedHistoryCalls, [(0, watchHistoryPageSize)]);
  });

  testWidgets('fetchMore, markUnwatched, and removeLogEntry work with WidgetRef',
      (tester) async {
    libraryApi.playedHistoryItems = [
      testItem(id: 'jf-1', name: 'Old Film', played: true),
    ];
    late WidgetRef widgetRef;
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          sessionControllerProvider.overrideWith(
              () => FakeSessionController(const SessionSignedIn(testUser))),
          socialAvailabilityProvider.overrideWith(() => FakeSocialAvailability(
              const SocialFeatures(watchHistory: true))),
          historyApiProvider.overrideWithValue(historyApi),
          libraryApiProvider.overrideWithValue(libraryApi),
        ],
        child: Consumer(
          builder: (context, ref, _) {
            widgetRef = ref;
            return const SizedBox.shrink();
          },
        ),
      ),
    );

    final morePlugin = await fetchMoreWatchHistory(
      widgetRef,
      startIndex: 500,
      fromPlugin: true,
    );
    expect(morePlugin.fromPlugin, isTrue);
    expect(historyApi.fetchCalls.last, (500, watchHistoryPageSize, null));

    final moreJellyfin = await fetchMoreWatchHistory(
      widgetRef,
      startIndex: 0,
      fromPlugin: false,
    );
    expect(moreJellyfin.fromPlugin, isFalse);
    expect(moreJellyfin.entries.single.itemId, 'jf-1');

    const entry = WatchHistoryEntry(
      entryId: 'ent-10',
      itemId: 'mov-10',
      kind: HistoryKind.movie,
      title: 'Tenet',
      source: HistorySource.log,
    );
    final beforeRev = widgetRef.read(userDataRevisionProvider);
    await markHistoryItemUnwatched(widgetRef, entry);
    expect(libraryApi.playedCalls, [('mov-10', false)]);
    expect(widgetRef.read(userDataOverridesProvider)['mov-10']?.played, isFalse);
    expect(historyApi.deletedItems, ['mov-10']);
    expect(widgetRef.read(userDataRevisionProvider), beforeRev + 1);

    // Unavailable plugin error during deleteItemHistory is ignored.
    historyApi.deleteItemError = const SocialException(SocialFailure.unavailable);
    await markHistoryItemUnwatched(widgetRef, entry);
    expect(widgetRef.read(userDataRevisionProvider), beforeRev + 2);

    // Non-unavailable error during deleteItemHistory is rethrown.
    historyApi.deleteItemError = const SocialException(SocialFailure.network);
    await expectLater(
      markHistoryItemUnwatched(widgetRef, entry),
      throwsA(isA<SocialException>()
          .having((e) => e.failure, 'failure', SocialFailure.network)),
    );

    // removeHistoryLogEntry requires entryId and calls deleteEntry.
    await expectLater(
      removeHistoryLogEntry(
        widgetRef,
        const WatchHistoryEntry(
          itemId: 'jf-2',
          kind: HistoryKind.movie,
          title: 'No EntryId',
        ),
      ),
      throwsArgumentError,
    );
    await removeHistoryLogEntry(widgetRef, entry);
    expect(historyApi.deletedEntries, ['ent-10']);
  });
}
