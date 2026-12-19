import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/providers.dart';
import '../../core/history/history_api.dart';
import '../../core/history/history_models.dart';
import '../../core/jellyfin/library_api.dart';
import '../../core/social/social_api.dart';
import '../library/library_providers.dart';
import '../library/user_data.dart';
import '../social/social_providers.dart';

const watchHistoryPageSize = 500;

final historyApiProvider =
    Provider<HistoryApi>((ref) => HistoryApi(ref.watch(jellyfinHttpProvider)));

final watchHistoryPluginAvailableProvider = Provider<bool>((ref) =>
    ref.watch(socialAvailabilityProvider.select((f) => f.watchHistory)));

const _emptyPage =
    WatchHistoryPage(entries: [], totalCount: 0, fromPlugin: false);

Future<WatchHistoryPage> _fetchFromJellyfin(
  LibraryApi libraryApi,
  String userId, {
  required int startIndex,
}) async {
  final page = await libraryApi.playedHistory(
    userId,
    startIndex: startIndex,
    limit: watchHistoryPageSize,
  );
  return WatchHistoryPage(
    entries: [
      for (final item in page.items) WatchHistoryEntry.fromJellyfinItem(item),
    ],
    totalCount: page.totalCount,
    fromPlugin: false,
  );
}

final watchHistoryProvider =
    FutureProvider.autoDispose<WatchHistoryPage>((ref) async {
  ref.watch(libraryRevisionProvider);
  ref.watch(userDataRevisionProvider);
  final userId = ref.watch(currentUserIdProvider);
  var availability = ref.watch(socialAvailabilityProvider
      .select((f) => (known: f.known, watchHistory: f.watchHistory)));

  if (!availability.known) {
    final resolved = await ref
        .read(socialAvailabilityProvider.notifier)
        .whenKnown(const Duration(seconds: 3));
    if (!ref.mounted) return _emptyPage;
    availability = (known: resolved.known, watchHistory: resolved.watchHistory);
  }

  if (availability.watchHistory) {
    try {
      return await ref
          .read(historyApiProvider)
          .fetch(startIndex: 0, limit: watchHistoryPageSize);
    } on SocialException catch (error) {
      if (error.failure != SocialFailure.unavailable) rethrow;
      if (!ref.mounted) return _emptyPage;
    }
  }

  return _fetchFromJellyfin(ref.read(libraryApiProvider), userId,
      startIndex: 0);
});

Future<WatchHistoryPage> fetchMoreWatchHistory(
  WidgetRef ref, {
  required int startIndex,
  required bool fromPlugin,
}) {
  if (fromPlugin) {
    return ref
        .read(historyApiProvider)
        .fetch(startIndex: startIndex, limit: watchHistoryPageSize);
  }
  return _fetchFromJellyfin(
    ref.read(libraryApiProvider),
    ref.read(currentUserIdProvider),
    startIndex: startIndex,
  );
}

Future<void> markHistoryItemUnwatched(
  WidgetRef ref,
  WatchHistoryEntry entry,
) async {
  final userId = ref.read(currentUserIdProvider);
  final libraryApi = ref.read(libraryApiProvider);
  final historyApi = ref.read(historyApiProvider);
  final pluginAvailable = ref.read(watchHistoryPluginAvailableProvider);

  final confirmed =
      await libraryApi.setPlayed(userId, entry.itemId, played: false);
  if (ref.context.mounted) {
    ref.read(userDataOverridesProvider.notifier).apply(entry.itemId, confirmed);
  }

  if (pluginAvailable) {
    try {
      await historyApi.deleteItemHistory(entry.itemId);
    } on SocialException catch (error) {
      if (error.failure != SocialFailure.unavailable) rethrow;
    }
  }

  if (ref.context.mounted) {
    ref.read(userDataRevisionProvider.notifier).bump();
  }
}

Future<void> removeHistoryLogEntry(
  WidgetRef ref,
  WatchHistoryEntry entry,
) async {
  final entryId = entry.entryId;
  if (entryId == null) {
    throw ArgumentError.value(entry, 'entry', 'entryId must not be null');
  }
  await ref.read(historyApiProvider).deleteEntry(entryId);
}
