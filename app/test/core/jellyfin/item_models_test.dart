import 'package:flutter_test/flutter_test.dart';
import 'package:wonderflix/core/jellyfin/item_models.dart';

void main() {
  test('film completo', () {
    final item = JellyfinItem.fromJson({
      'Id': 'm1',
      'Name': 'Dune: Parte Due',
      'Type': 'Movie',
      'Overview': 'Paul Atreides…',
      'ProductionYear': 2024,
      'OfficialRating': 'PG-13',
      'CommunityRating': 8.4,
      'RunTimeTicks': 99600000000,
      'Genres': ['Fantascienza', 'Avventura'],
      'ImageTags': {'Primary': 'p1', 'Logo': 'l1'},
      'BackdropImageTags': ['b1'],
      'ImageBlurHashes': {
        'Primary': {'p1': 'LEHV6nWB2yk8'},
      },
      'UserData': {
        'Played': false,
        'IsFavorite': true,
        'PlaybackPositionTicks': 13940000000,
        'PlayedPercentage': 14.0,
      },
      'People': [
        {'Id': 'p9', 'Name': 'Zendaya', 'Role': 'Chani', 'Type': 'Actor', 'PrimaryImageTag': 'pp9'},
      ],
      'RemoteTrailers': [
        {'Url': 'https://youtube.com/watch?v=x', 'Name': 'Trailer'},
      ],
      'LocalTrailerCount': 1,
    });

    expect(item.kind, ItemKind.movie);
    expect(item.runtime, const Duration(hours: 2, minutes: 46));
    expect(item.genres, ['Fantascienza', 'Avventura']);
    expect(item.imageTags['Logo'], 'l1');
    expect(item.backdropTags, ['b1']);
    expect(item.blurHashes['Primary']?['p1'], 'LEHV6nWB2yk8');
    expect(item.userData.isFavorite, isTrue);
    expect(item.userData.playbackPosition, const Duration(minutes: 23, seconds: 14));
    expect(item.userData.progress, closeTo(0.14, 0.0001));
    expect(item.people.single.role, 'Chani');
    expect(item.remoteTrailers.single.url, 'https://youtube.com/watch?v=x');
    expect(item.localTrailerCount, 1);
  });

  test('trailer senza indirizzo vengono scartati', () {
    final item = JellyfinItem.fromJson({
      'Id': 'm1',
      'Name': 'X',
      'Type': 'Movie',
      'RemoteTrailers': [
        {'Url': null},
        {'Url': ''},
        {'Url': 'https://y'},
      ],
    });
    expect(item.remoteTrailers.single.url, 'https://y');
  });

  test('episodio', () {
    final item = JellyfinItem.fromJson({
      'Id': 'e4',
      'Name': 'Please Hold to My Hand',
      'Type': 'Episode',
      'SeriesId': 's1',
      'SeriesName': 'The Last of Us',
      'SeasonId': 'se1',
      'IndexNumber': 4,
      'ParentIndexNumber': 1,
      'SeriesPrimaryImageTag': 'sp1',
      'ParentBackdropItemId': 's1',
      'ParentBackdropImageTags': ['sb1'],
    });
    expect(item.kind, ItemKind.episode);
    expect(item.seriesName, 'The Last of Us');
    expect(item.indexNumber, 4);
    expect(item.parentIndexNumber, 1);
    expect(item.parentBackdropTags, ['sb1']);
  });

  test('campi mancanti e tipo sconosciuto hanno valori di default', () {
    final item = JellyfinItem.fromJson({'Id': 'x', 'Type': 'Folder'});
    expect(item.kind, ItemKind.other);
    expect(item.name, '');
    expect(item.genres, isEmpty);
    expect(item.userData.played, isFalse);
    expect(item.userData.progress, isNull);
    expect(item.runtime, isNull);
    expect(item.sortName, isNull);
    expect(item.dateCreated, isNull);
  });

  test('chiave d\'ordinamento e data di aggiunta', () {
    final item = JellyfinItem.fromJson({
      'Id': 'm1',
      'Name': 'The Matrix',
      'Type': 'Movie',
      'SortName': 'matrix',
      'DateCreated': '2024-03-01T10:20:30.1234567Z',
    });
    expect(item.sortName, 'matrix');
    expect(item.dateCreated, DateTime.utc(2024, 3, 1, 10, 20, 30, 123, 456));
  });

  test('DateLastMediaAdded', () {
    final item = JellyfinItem.fromJson({
      'Id': 's',
      'Name': 'S',
      'Type': 'Series',
      'DateLastMediaAdded': '2026-11-10T08:00:00Z',
    });
    expect(item.dateLastMediaAdded, DateTime.utc(2026, 11, 10, 8));
    expect(JellyfinItem.fromJson({'Id': 's', 'Type': 'Series'}).dateLastMediaAdded,
        isNull);
  });

  test('data di aggiunta non valida: null', () {
    final item = JellyfinItem.fromJson(
        {'Id': 'm1', 'Type': 'Movie', 'DateCreated': 'ieri'});
    expect(item.dateCreated, isNull);
  });

  test('la data d\'uscita, se c\'è', () {
    final item = JellyfinItem.fromJson({
      'Id': 'm1',
      'Name': 'Matrix',
      'Type': 'Movie',
      'PremiereDate': '1999-03-31T00:00:00.0000000Z',
    });
    expect(item.premiereDate, DateTime.utc(1999, 3, 31));
    expect(
        JellyfinItem.fromJson({'Id': 'm2', 'Name': 'x', 'Type': 'Movie'})
            .premiereDate,
        isNull);
  });

  test('stato e fine di una serie, se ci sono', () {
    final item = JellyfinItem.fromJson({
      'Id': 's1',
      'Name': 'Arcane',
      'Type': 'Series',
      'Status': 'Ended',
      'EndDate': '2024-01-23T00:11:00.0000000Z',
    });
    expect(item.status, 'Ended');
    expect(item.endDate, DateTime.utc(2024, 1, 23, 0, 11));
    final bare = JellyfinItem.fromJson({'Id': 's2', 'Name': 'x', 'Type': 'Series'});
    expect(bare.status, isNull);
    expect(bare.endDate, isNull);
  });

  test('recursiveItemCount: gli episodi di una serie, se chiesti', () {
    final series = JellyfinItem.fromJson({
      'Id': 's1',
      'Name': 'From',
      'Type': 'Series',
      'RecursiveItemCount': 40,
      'UserData': {'UnplayedItemCount': 40},
    });
    expect(series.recursiveItemCount, 40);
    expect(series.userData.unplayedItemCount, 40);
    expect(
        JellyfinItem.fromJson({'Id': 's2', 'Name': 'x', 'Type': 'Series'})
            .recursiveItemCount,
        isNull);
  });

  test('progress è null se già visto', () {
    const data = UserItemData(played: true, playedPercentage: 50);
    expect(data.progress, isNull);
    expect(data.copyWith(played: false).progress, 0.5);
  });

  test('progress c\'è per un titolo visto che si sta riguardando', () {
    const data = UserItemData(
        played: true, playbackPositionTicks: 500, playedPercentage: 40);
    expect(data.progress, 0.4);
  });

  test('ItemKind.parse', () {
    expect(ItemKind.parse('Series'), ItemKind.series);
    expect(ItemKind.parse(''), ItemKind.other);
    expect(ItemKind.parse(null), ItemKind.other);
  });

  test('durationToTicks è l\'inverso di ticksToDuration', () {
    expect(durationToTicks(const Duration(seconds: 90)), 900000000);
    expect(ticksToDuration(durationToTicks(const Duration(minutes: 23))),
        const Duration(minutes: 23));
  });

  test('copyWith aggiorna minutaggio e percentuale', () {
    const data = UserItemData(
        isFavorite: true, playbackPositionTicks: 10, playedPercentage: 1);
    final next =
        data.copyWith(playbackPositionTicks: 600000000, playedPercentage: 50);
    expect(next.playbackPositionTicks, 600000000);
    expect(next.playedPercentage, 50);
    expect(next.isFavorite, isTrue);
    expect(data.copyWith(played: true).playbackPositionTicks, 10);
  });

  test('capitoli e anteprime trickplay', () {
    final item = JellyfinItem.fromJson({
      'Id': 'm1',
      'Name': 'Dune',
      'Type': 'Movie',
      'Chapters': [
        {'StartPositionTicks': 0, 'Name': 'Inizio'},
        {'StartPositionTicks': 27000000000, 'Name': 'Arrakis'},
      ],
      'Trickplay': {
        'ms1': {
          '320': {
            'Width': 320,
            'Height': 180,
            'TileWidth': 10,
            'TileHeight': 10,
            'ThumbnailCount': 700,
            'Interval': 10000,
          },
        },
      },
    });
    expect(item.chapters.map((c) => c.name), ['Inizio', 'Arrakis']);
    expect(item.chapters[1].start, const Duration(minutes: 45));
    final info = item.trickplay['ms1']![320]!;
    expect(info.width, 320);
    expect(info.height, 180);
    expect(info.tileWidth, 10);
    expect(info.tileHeight, 10);
    expect(info.thumbnailCount, 700);
    expect(info.interval, const Duration(seconds: 10));
  });

  test('senza capitoli né trickplay', () {
    final item =
        JellyfinItem.fromJson({'Id': 'm1', 'Name': 'Dune', 'Type': 'Movie'});
    expect(item.chapters, isEmpty);
    expect(item.trickplay, isEmpty);
  });
}
