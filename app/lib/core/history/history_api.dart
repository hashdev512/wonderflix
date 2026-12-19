import 'package:logging/logging.dart';

import '../jellyfin/api_exception.dart';
import '../jellyfin/jellyfin_http.dart';
import '../jellyfin/json_fields.dart';
import '../social/social_api.dart';
import 'history_models.dart';

final _log = Logger('history');

/// Endpoint della cronologia personale del plugin "WonderFlix Watch Party".
/// Lancia solo [SocialException].
class HistoryApi {
  HistoryApi(this._http);

  static const _base = '/WonderFlixWatchParty';
  static const _quiet = {403, 404, 409, 429};

  final JellyfinHttp _http;

  Future<WatchHistoryPage> fetch({
    int startIndex = 0,
    int limit = 500,
    HistoryKind? kind,
  }) =>
      _call(() async {
        final json = asJsonMap(await _http.get(
          '$_base/History',
          query: {
            'startIndex': startIndex,
            'limit': limit,
            if (kind != null) 'kind': kind.name,
          },
          quietStatuses: _quiet,
        ));
        final entries = jsonList(json['Entries'], WatchHistoryEntry.fromJson);
        return WatchHistoryPage(
          entries: entries,
          totalCount: jsonInt(json, 'TotalCount') ?? entries.length,
          fromPlugin: true,
        );
      });

  Future<void> deleteEntry(String entryId) => _call(() => _http.delete(
      '$_base/History/Entries/$entryId',
      quietStatuses: _quiet));

  Future<void> deleteItemHistory(String itemId) => _call(() => _http.delete(
      '$_base/History/Items/$itemId',
      quietStatuses: _quiet));

  Future<T> _call<T>(Future<T> Function() request) async {
    try {
      return await request();
    } on NotFoundException {
      throw const SocialException(SocialFailure.unavailable);
    } on UnauthorizedException {
      throw const SocialException(SocialFailure.forbidden);
    } on ForbiddenException {
      throw const SocialException(SocialFailure.forbidden);
    } on ServerErrorException catch (error) {
      throw SocialException(switch (error.statusCode) {
        400 => SocialFailure.forbidden,
        409 => SocialFailure.conflict,
        429 => SocialFailure.rateLimited,
        _ => SocialFailure.network,
      });
    } on ApiException {
      throw const SocialException(SocialFailure.network);
    } on Object catch (error) {
      _log.info('risposta cronologia del plugin non valida: '
          '${error.runtimeType}');
      throw const SocialException(SocialFailure.network);
    }
  }
}
