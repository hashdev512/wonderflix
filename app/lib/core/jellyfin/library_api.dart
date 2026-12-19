import 'dart:math';

import 'package:dio/dio.dart';

import 'api_exception.dart';
import 'genre_labels.dart';
import 'item_models.dart';
import 'item_query.dart';
import 'jellyfin_http.dart';
import 'media_info_models.dart';

/// Endpoint della libreria (Jellyfin 10.11). Lancia solo `ApiException`.
class LibraryApi {
  LibraryApi(this._http);

  final JellyfinHttp _http;

  Future<ItemPage> items(
    ItemQuery query, {
    required String userId,
    required int startIndex,
    required int limit,
    CancelToken? cancelToken,
  }) async {
    final data = await _http.get('/Items',
        query: query.toQueryParameters(
            userId: userId, startIndex: startIndex, limit: limit),
        cancelToken: cancelToken);
    return parseJson(
        data,
        (json) => ItemPage(
            _items(json), (json['TotalRecordCount'] as num?)?.toInt() ?? 0));
  }

  /// Titoli non visti presi a caso (spec M §8.4, "Cosa guardo stasera?"):
  /// [limit] titoli dei tipi [kinds], del genere [genre] e con voto almeno
  /// [minRating], se ci sono (Jellyfin non ha un voto massimo). Con la
  /// trama, il numero di stagioni (`ChildCount`) e quello degli episodi
  /// (`RecursiveItemCount`): senza, Jellyfin non conta gli episodi visti di
  /// una serie e non si saprebbe se è mai iniziata.
  Future<ItemPage> randomUnplayed(String userId,
      {required Set<ItemKind> kinds,
      String? genre,
      double? minRating,
      required int limit}) async {
    final data = await _http.get('/Items', query: {
      ...cardImageParams,
      'fields':
          '${cardImageParams['fields']},Overview,ChildCount,RecursiveItemCount',
      'userId': userId,
      'recursive': true,
      'includeItemTypes':
          (kinds.map((kind) => kind.apiName).toList()..sort()).join(','),
      'isPlayed': false,
      'sortBy': 'Random',
      'limit': limit,
      'enableTotalRecordCount': true,
      // Un'etichetta italiana copre più nomi del server: Jellyfin li unisce con `|`.
      'genres': ?(genre == null ? null : genreServerNames(genre).join('|')),
      'minCommunityRating': ?minRating,
    });
    return parseJson(
        data,
        (json) => ItemPage(
            _items(json), (json['TotalRecordCount'] as num?)?.toInt() ?? 0));
  }

  Future<List<JellyfinItem>> resume(String userId, {int limit = 20}) async =>
      _list(await _http.get('/UserItems/Resume', query: {
        ...cardImageParams,
        'userId': userId,
        'limit': limit,
        'mediaTypes': 'Video',
        'includeItemTypes': 'Movie,Episode',
      }));

  /// [dateCutoff]: ignora le serie non guardate da prima di questa data.
  Future<List<JellyfinItem>> nextUp(
    String userId, {
    String? seriesId,
    int limit = 20,
    bool enableResumable = false,
    DateTime? dateCutoff,
  }) async =>
      _list(await _http.get('/Shows/NextUp', query: {
        ...cardImageParams,
        'userId': userId,
        'limit': limit,
        'enableResumable': enableResumable,
        'seriesId': ?seriesId,
        'nextUpDateCutoff': ?dateCutoff?.toUtc().toIso8601String(),
      }));

  Future<JellyfinItem> item(String userId, String itemId) async => parseJson(
      await _http.get('/Items/$itemId', query: {'userId': userId}),
      JellyfinItem.fromJson);

  /// Le versioni del file e le loro tracce (spec R §7.4): `JellyfinItem` non
  /// ha `MediaSources`.
  Future<ItemMediaInfo> mediaInfo(String userId, String itemId) async =>
      parseJson(
          await _http.get('/Items/$itemId',
              query: {'userId': userId, 'fields': 'MediaSources'}),
          ItemMediaInfo.fromItemJson);

  Future<List<JellyfinItem>> seasons(String userId, String seriesId) async =>
      _list(await _http.get('/Shows/$seriesId/Seasons', query: {
        ...cardImageParams,
        'userId': userId,
        // Gli episodi di ogni stagione, per le schede.
        'fields': '${cardImageParams['fields']},ChildCount',
      }));

  Future<List<JellyfinItem>> episodes(
          String userId, String seriesId, String seasonId) async =>
      _list(await _http.get('/Shows/$seriesId/Episodes', query: {
        ...cardImageParams,
        'userId': userId,
        'seasonId': seasonId,
        'fields': 'Overview,PrimaryImageAspectRatio',
      }));

  /// Tutti gli episodi veri della serie, in ordine e con le immagini delle
  /// card (spec H §9.2, viste Serie e Stagione): senza i mancanti, che non
  /// si possono guardare.
  Future<List<JellyfinItem>> allEpisodes(String userId, String seriesId) async =>
      _list(await _http.get('/Shows/$seriesId/Episodes', query: {
        ...cardImageParams,
        'userId': userId,
        'isMissing': false,
      }));

  /// Episodio che segue [episodeId] nella serie, anche nella stagione dopo;
  /// `null` se è l'ultimo.
  Future<JellyfinItem?> nextEpisode(
      String userId, String seriesId, String episodeId) async {
    final episodes = _list(await _http.get('/Shows/$seriesId/Episodes', query: {
      ...cardImageParams,
      'userId': userId,
      'startItemId': episodeId,
      'limit': 2,
      'isMissing': false,
      'fields': 'Overview,PrimaryImageAspectRatio',
    }));
    final index = episodes.indexWhere((e) => e.id == episodeId);
    return index >= 0 && index + 1 < episodes.length ? episodes[index + 1] : null;
  }

  /// Episodio che precede [episodeId] nella serie, anche nella stagione
  /// prima (spec H §8.1); `null` se è il primo. Jellyfin toglie i mancanti
  /// prima di cercare i vicini.
  Future<JellyfinItem?> previousEpisode(
      String userId, String seriesId, String episodeId) async {
    final episodes = _list(await _http.get('/Shows/$seriesId/Episodes', query: {
      ...cardImageParams,
      'userId': userId,
      'adjacentTo': episodeId,
      'isMissing': false,
      'fields': 'Overview,PrimaryImageAspectRatio',
    }));
    final index = episodes.indexWhere((e) => e.id == episodeId);
    return index > 0 ? episodes[index - 1] : null;
  }

  /// Quanti id al massimo per richiesta di [itemsByIds]: ogni id pesa circa
  /// 35 byte nell'indirizzo (32 caratteri e la virgola codificata), e oltre
  /// gli 8 KB che Kestrel e nginx accettano di norma la risposta è un errore
  /// (414 o 400).
  static const itemsByIdsChunk = 100;

  /// Gli elementi [ids] (la coda del watch party, spec H §8.5), in ordine
  /// qualunque: quelli cancellati o che l'utente non vede mancano. Con la
  /// sinossi (`Overview`, che Jellyfin manda solo se richiesta): serve al
  /// post-play del party. Con [ids] vuoto non parte nessuna richiesta: un
  /// `ids=` vuoto farebbe rispondere a Jellyfin con le viste della libreria.
  /// Le liste lunghe (le saghe grandi di "Continua la saga") si chiedono a
  /// gruppi di [itemsByIdsChunk], tutti insieme, e si ridanno nell'ordine dei
  /// gruppi.
  Future<List<JellyfinItem>> itemsByIds(
      String userId, List<String> ids) async {
    if (ids.isEmpty) return const [];
    final chunks = [
      for (var start = 0; start < ids.length; start += itemsByIdsChunk)
        ids.sublist(start, min(start + itemsByIdsChunk, ids.length)),
    ];
    final results = await Future.wait([
      for (final chunk in chunks)
        _http.get('/Items', query: {
          ...cardImageParams,
          'fields': '${cardImageParams['fields']},Overview,ChildCount',
          'userId': userId,
          'ids': chunk.join(','),
        }),
    ]);
    return [for (final data in results) ..._list(data)];
  }

  /// Le ultime visioni dell'utente (spec M §8.3, "Perché hai visto X"): film
  /// ed episodi visti, dal più recente. Solo i dati di base: servono tipo,
  /// nome e serie.
  Future<List<JellyfinItem>> playHistory(String userId,
          {required int limit}) async =>
      _list(await _http.get('/Items', query: {
        'userId': userId,
        'includeItemTypes': 'Movie,Episode',
        'isPlayed': true,
        'sortBy': 'DatePlayed',
        'sortOrder': 'Descending',
        'recursive': true,
        'limit': limit,
        'enableImages': false,
        'enableUserData': false,
      }));

  /// Le visioni dell'utente paginate per la Cronologia (fallback quando il
  /// plugin non espone `watchHistory`).
  Future<ItemPage> playedHistory(String userId,
      {int startIndex = 0, int limit = 500}) async {
    final data = await _http.get('/Items', query: {
      ...cardImageParams,
      'userId': userId,
      'includeItemTypes': 'Movie,Episode',
      'isPlayed': true,
      'sortBy': 'DatePlayed',
      'sortOrder': 'Descending',
      'recursive': true,
      'startIndex': startIndex,
      'limit': limit,
      'enableTotalRecordCount': true,
      'enableUserData': true,
    });
    return parseJson(
        data,
        (json) => ItemPage(
            _items(json), (json['TotalRecordCount'] as num?)?.toInt() ?? 0));
  }

  /// I film visti dall'utente, dal più recente (spec M §8.3, "Continua la
  /// saga"): servono solo gli id, quindi niente campi in più.
  Future<List<JellyfinItem>> playedMovies(String userId,
          {required int limit}) async =>
      _list(await _http.get('/Items', query: {
        'userId': userId,
        'includeItemTypes': 'Movie',
        'isPlayed': true,
        'sortBy': 'DatePlayed',
        'sortOrder': 'Descending',
        'recursive': true,
        'limit': limit,
        'enableImages': false,
        'enableUserData': false,
        'fields': '',
      }));

  /// I titoli della saga [collectionId] che l'utente vede, in ordine di
  /// uscita (spec K §8.1). Senza `recursive`: i titoli sono collegati alla
  /// collezione, non suoi discendenti.
  Future<List<JellyfinItem>> collectionItems(
          String userId, String collectionId) async =>
      _list(await _http.get('/Items', query: {
        ...cardImageParams,
        'userId': userId,
        'parentId': collectionId,
        'sortBy': 'PremiereDate,ProductionYear,SortName',
        'sortOrder': 'Ascending',
      }));

  /// [startItemId] e gli episodi che lo seguono nella serie, anche nelle
  /// stagioni dopo (al massimo [limit]); senza gli episodi mancanti. Solo i
  /// dati di base (servono gli id): niente immagini, dati utente e campi in
  /// più.
  Future<List<JellyfinItem>> episodesFrom(
          String userId, String seriesId, String startItemId,
          {int limit = 50}) async =>
      _list(await _http.get('/Shows/$seriesId/Episodes', query: {
        'userId': userId,
        'startItemId': startItemId,
        'limit': limit,
        'isMissing': false,
        'enableImages': false,
        'enableUserData': false,
      }));

  /// Trailer salvati sul server accanto all'elemento.
  Future<List<JellyfinItem>> localTrailers(String userId, String itemId) async {
    final data = await _http
        .get('/Items/$itemId/LocalTrailers', query: {'userId': userId});
    if (data is! List) throw const ServerErrorException(null);
    return data
        .whereType<Map<String, dynamic>>()
        .map(JellyfinItem.fromJson)
        .toList();
  }

  Future<List<JellyfinItem>> similar(String userId, String itemId,
          {int limit = 12}) async =>
      _list(await _http.get('/Items/$itemId/Similar',
          query: {...cardImageParams, 'userId': userId, 'limit': limit}));

  /// Generi presenti per [kind], con le etichette italiane e senza doppioni
  /// (Filters2 li dà nel nome del server, anche in inglese). Gli anni non
  /// servono più alla sala per genere.
  Future<LibraryFilters> filters(String userId, ItemKind kind) async =>
      parseJson(
        await _http.get('/Items/Filters2', query: {
          'userId': userId,
          'includeItemTypes': kind.apiName,
          'recursive': true,
        }),
        (json) {
          final genres = {
            for (final g in (json['Genres'] as List? ?? const []))
              if (g is Map && g['Name'] is String)
                genreLabel(g['Name'] as String),
          }.toList()
            ..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
          return LibraryFilters(genres: genres);
        },
      );

  Future<ItemPage> searchPeople(
    String userId,
    String term, {
    int startIndex = 0,
    int limit = 12,
    CancelToken? cancelToken,
  }) async =>
      parseJson(
        await _http.get('/Persons',
            query: {
              'userId': userId,
              'searchTerm': term,
              'startIndex': startIndex,
              'limit': limit,
            },
            cancelToken: cancelToken),
        (json) => ItemPage(
            _items(json), (json['TotalRecordCount'] as num?)?.toInt() ?? 0),
      );

  Future<UserItemData> setFavorite(String userId, String itemId,
          {required bool favorite}) =>
      _toggle('/UserFavoriteItems/$itemId', userId, favorite);

  Future<UserItemData> setPlayed(String userId, String itemId,
          {required bool played}) =>
      _toggle('/UserPlayedItems/$itemId', userId, played);

  /// Punto di ripresa di [itemId]; a 0 il titolo esce da "Continua a
  /// guardare". Lo stato "visto" resta.
  Future<UserItemData> setPlaybackPosition(
          String userId, String itemId, int ticks) async =>
      parseJson(
          await _http.post('/UserItems/$itemId/UserData',
              query: {'userId': userId},
              body: {'PlaybackPositionTicks': ticks}),
          UserItemData.fromJson);

  Future<UserItemData> _toggle(String path, String userId, bool on) async {
    final query = {'userId': userId};
    final data = on
        ? await _http.post(path, query: query)
        : await _http.delete(path, query: query);
    return parseJson(data, UserItemData.fromJson);
  }
}

List<JellyfinItem> _items(Map<String, dynamic> json) =>
    (json['Items'] as List? ?? const [])
        .cast<Map<String, dynamic>>()
        .map(JellyfinItem.fromJson)
        .toList();

List<JellyfinItem> _list(Object? data) => parseJson(data, _items);
