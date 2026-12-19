import 'package:flutter_test/flutter_test.dart';
import 'package:wonderflix/core/history/history_api.dart';
import 'package:wonderflix/core/history/history_models.dart';
import 'package:wonderflix/core/jellyfin/image_urls.dart';
import 'package:wonderflix/core/jellyfin/item_models.dart';
import 'package:wonderflix/core/jellyfin/jellyfin_http.dart';
import 'package:wonderflix/core/jellyfin/library_api.dart';
import 'package:wonderflix/core/social/social_api.dart';

import '../../support/fake_adapter.dart';
import '../../support/test_data.dart';

void main() {
  late FakeAdapter adapter;
  late JellyfinHttp http;
  late HistoryApi api;
  late LibraryApi libraryApi;

  setUp(() {
    adapter = FakeAdapter((_) => const FakeResponse(204));
    http = JellyfinHttp(
        baseUrl: testServerUrl, clientInfo: testClientInfo, adapter: adapter);
    api = HistoryApi(http);
    libraryApi = LibraryApi(http);
  });

  test('fetch parses PascalCase entries and passes pagination/kind params',
      () async {
    adapter.handler = (_) => const FakeResponse(200, {
          'Entries': [
            {
              'EntryId': 'ent-1',
              'ItemId': 'ep-1',
              'Kind': 'Episode',
              'Title': 'Pilot',
              'SeriesId': 'ser-1',
              'SeriesName': 'Severance',
              'SeasonId': 'sea-1',
              'SeasonNumber': 1,
              'EpisodeNumber': 5,
              'ProductionYear': 2022,
              'RuntimeTicks': 30000000000,
              'WatchedAt': '2026-12-19T15:30:00Z',
              'PlayCount': 2,
              'Source': 'log',
              'IsPlayed': true,
              'PrimaryImageTag': 'p-ep',
              'SeriesPrimaryImageTag': 'p-ser',
              'BackdropItemId': 'ser-1',
              'BackdropImageTag': 'b-ser',
            },
            {
              'ItemId': 'mov-1',
              'Kind': 'Movie',
              'Title': 'Arrival',
              'ProductionYear': 2016,
              'RuntimeTicks': 69600000000,
              'Source': 'jellyfin',
              'IsPlayed': true,
            },
          ],
          'TotalCount': 42,
        });

    final page = await api.fetch(
        startIndex: 25, limit: 100, kind: HistoryKind.episode);
    final req = adapter.requests.single;
    expect(req.method, 'GET');
    expect(req.path, '/WonderFlixWatchParty/History');
    expect(req.queryParameters, {
      'startIndex': 25,
      'limit': 100,
      'kind': 'episode',
    });

    expect(page.fromPlugin, isTrue);
    expect(page.totalCount, 42);
    expect(page.entries, hasLength(2));

    final ep = page.entries.first;
    expect(ep.entryId, 'ent-1');
    expect(ep.key, 'log:ent-1');
    expect(ep.itemId, 'ep-1');
    expect(ep.kind, HistoryKind.episode);
    expect(ep.title, 'Pilot');
    expect(ep.seriesId, 'ser-1');
    expect(ep.seriesName, 'Severance');
    expect(ep.seasonId, 'sea-1');
    expect(ep.seasonNumber, 1);
    expect(ep.episodeNumber, 5);
    expect(ep.episodeLabel, 'S01E05');
    expect(ep.detailRoute, '/item/ser-1?season=sea-1');
    expect(ep.runtime, const Duration(minutes: 50));
    expect(ep.watchedAt, DateTime.utc(2026, 12, 19, 15, 30));
    expect(ep.playCount, 2);
    expect(ep.source, HistorySource.log);
    expect(ep.isPlayed, isTrue);
    expect(ep.primaryImageTag, 'p-ep');
    expect(ep.seriesPrimaryImageTag, 'p-ser');
    expect(ep.backdropItemId, 'ser-1');
    expect(ep.backdropImageTag, 'b-ser');

    final mov = page.entries.last;
    expect(mov.entryId, isNull);
    expect(mov.key, 'jf:mov-1');
    expect(mov.kind, HistoryKind.movie);
    expect(mov.source, HistorySource.jellyfin);
    expect(mov.playCount, 1);
    expect(mov.watchedAt, isNull);
    expect(mov.detailRoute, '/item/mov-1');
    expect(mov.episodeLabel, isNull);
  });

  test('fetch omits kind query parameter when null', () async {
    adapter.handler = (_) => const FakeResponse(200, {
          'Entries': [],
          'TotalCount': 0,
        });
    await api.fetch(startIndex: 0, limit: 500);
    expect(adapter.requests.single.queryParameters.containsKey('kind'), isFalse);
  });

  test('deleteEntry and deleteItemHistory call expected routes', () async {
    await api.deleteEntry('ent-9');
    expect(adapter.requests.last.method, 'DELETE');
    expect(
        adapter.requests.last.path, '/WonderFlixWatchParty/History/Entries/ent-9');

    await api.deleteItemHistory('mov-3');
    expect(adapter.requests.last.method, 'DELETE');
    expect(
        adapter.requests.last.path, '/WonderFlixWatchParty/History/Items/mov-3');
  });

  test('maps HTTP errors into SocialException matching SocialApi', () async {
    Future<void> expectFailure(int status, SocialFailure expected) async {
      adapter.handler = (_) => FakeResponse(status);
      await expectLater(
        api.fetch(),
        throwsA(isA<SocialException>()
            .having((e) => e.failure, 'failure', expected)),
      );
    }

    await expectFailure(404, SocialFailure.unavailable);
    await expectFailure(400, SocialFailure.forbidden);
    await expectFailure(401, SocialFailure.forbidden);
    await expectFailure(403, SocialFailure.forbidden);
    await expectFailure(409, SocialFailure.conflict);
    await expectFailure(429, SocialFailure.rateLimited);
    await expectFailure(500, SocialFailure.network);

    adapter.handler = (_) => const FakeResponse(200, 'not-a-map');
    await expectLater(
      api.fetch(),
      throwsA(isA<SocialException>()
          .having((e) => e.failure, 'failure', SocialFailure.network)),
    );
  });

  test('WatchHistoryEntry.fromJellyfinItem maps movie and episode fields', () {
    final movie = JellyfinItem.fromJson({
      'Id': 'm1',
      'Name': 'Dune',
      'Type': 'Movie',
      'ProductionYear': 2021,
      'RunTimeTicks': 93000000000,
      'ImageTags': {'Primary': 'p-m1'},
      'BackdropImageTags': ['b-m1'],
      'UserData': {
        'Played': true,
        'LastPlayedDate': '2026-11-01T20:00:00Z',
        'PlayCount': 3,
      },
    });
    final movieEntry = WatchHistoryEntry.fromJellyfinItem(movie);
    expect(movieEntry.kind, HistoryKind.movie);
    expect(movieEntry.source, HistorySource.jellyfin);
    expect(movieEntry.playCount, 3);
    expect(movieEntry.watchedAt, DateTime.utc(2026, 11, 1, 20));
    expect(movieEntry.backdropItemId, 'm1');
    expect(movieEntry.backdropImageTag, 'b-m1');
    expect(movieEntry.detailRoute, '/item/m1');

    final episode = JellyfinItem.fromJson({
      'Id': 'e1',
      'Name': 'Good News About Hell',
      'Type': 'Episode',
      'SeriesId': 's1',
      'SeriesName': 'Severance',
      'SeasonId': 'sn1',
      'ParentIndexNumber': 1,
      'IndexNumber': 2,
      'ImageTags': {'Primary': 'p-e1'},
      'SeriesPrimaryImageTag': 'p-s1',
      'ParentBackdropItemId': 's1',
      'ParentBackdropImageTags': ['b-s1'],
      'UserData': {
        'Played': true,
        'PlayCount': 0,
      },
    });
    final epEntry = WatchHistoryEntry.fromJellyfinItem(episode);
    expect(epEntry.kind, HistoryKind.episode);
    expect(epEntry.playCount, 1);
    expect(epEntry.episodeLabel, 'S01E02');
    expect(epEntry.backdropItemId, 's1');
    expect(epEntry.backdropImageTag, 'b-s1');
    expect(epEntry.detailRoute, '/item/s1?season=sn1');

    final orphanEpisode = WatchHistoryEntry(
      itemId: 'e-orphan',
      kind: HistoryKind.episode,
      title: 'Special',
    );
    expect(orphanEpisode.detailRoute, '/item/e-orphan');
  });

  test('UserItemData parses and preserves lastPlayedDate and playCount', () {
    final data = UserItemData.fromJson({
      'Played': true,
      'IsFavorite': true,
      'PlaybackPositionTicks': 100,
      'LastPlayedDate': '2026-10-05T12:00:00Z',
      'PlayCount': 4,
    });
    expect(data.lastPlayedDate, DateTime.utc(2026, 10, 5, 12));
    expect(data.playCount, 4);

    final copied = data.copyWith(played: false);
    expect(copied.played, isFalse);
    expect(copied.lastPlayedDate, DateTime.utc(2026, 10, 5, 12));
    expect(copied.playCount, 4);
  });

  test('ImageUrls.backdropWithTag builds tagged backdrop URL', () {
    final urls = ImageUrls(testServerUrl);
    final ref = urls.backdropWithTag('item-1', 'tag-9', maxWidth: 1280);
    expect(
      ref.url,
      'https://media.example.com/Items/item-1/Images/Backdrop/0?tag=tag-9&maxWidth=1280&quality=90',
    );
  });

  test('LibraryApi.playedHistory sends expected query params', () async {
    adapter.handler = (_) => const FakeResponse(200, {
          'Items': [
            {
              'Id': 'm1',
              'Name': 'Arrival',
              'Type': 'Movie',
              'UserData': {
                'Played': true,
                'LastPlayedDate': '2026-12-01T18:00:00Z',
                'PlayCount': 2,
              },
            },
          ],
          'TotalRecordCount': 77,
        });

    final page = await libraryApi.playedHistory('u1', startIndex: 10, limit: 25);
    final req = adapter.requests.single;
    expect(req.path, '/Items');
    expect(req.queryParameters['userId'], 'u1');
    expect(req.queryParameters['includeItemTypes'], 'Movie,Episode');
    expect(req.queryParameters['isPlayed'], true);
    expect(req.queryParameters['sortBy'], 'DatePlayed');
    expect(req.queryParameters['sortOrder'], 'Descending');
    expect(req.queryParameters['recursive'], true);
    expect(req.queryParameters['startIndex'], 10);
    expect(req.queryParameters['limit'], 25);
    expect(req.queryParameters['enableTotalRecordCount'], true);
    expect(req.queryParameters['enableUserData'], true);
    expect(page.totalCount, 77);
    expect(page.items.single.userData.lastPlayedDate,
        DateTime.utc(2026, 12, 1, 18));
    expect(page.items.single.userData.playCount, 2);
  });
}
