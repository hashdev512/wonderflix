import 'package:logging/logging.dart';

import '../jellyfin/api_exception.dart';
import '../jellyfin/jellyfin_http.dart';
import 'invite_models.dart';

final _log = Logger('invites');

/// Errori delle chiamate pubbliche sugli inviti.
enum InviteFailure {
  /// 404: plugin assente o vecchio (il plugin non risponde mai 404 di suo).
  unavailable,

  /// 400 `InvalidInvite`.
  invalidInvite,

  /// 410 `InviteExpired`.
  inviteExpired,

  /// 410 `InviteExhausted`.
  inviteExhausted,

  /// 410 `InviteRevoked`.
  inviteRevoked,

  /// 409 `TemplateMissing`.
  templateMissing,

  /// 400 `InvalidUsername`.
  invalidUsername,

  /// 409 `UsernameTaken`.
  usernameTaken,

  /// 400 `WeakPassword`.
  weakPassword,

  /// 400 `InvalidEmail`.
  invalidEmail,

  /// 400 `InvalidDiscord`.
  invalidDiscord,

  /// 400 `MemberNotFound`.
  memberNotFound,

  /// 503 `ChannelOff`: canale di contatto non configurato sul server.
  channelOff,

  /// 502 `SendFailed`: verifica o invio sul canale non riuscito.
  sendFailed,

  /// 429: troppe richieste.
  rateLimited,

  /// Altro 400, 401, 403, 409 o 410 senza `Code` noto.
  invalid,

  /// Rete, 502/503/504 senza il loro `Code` (proxy) o risposta inattesa.
  network,
}

class InviteException implements Exception {
  const InviteException(this.failure);

  final InviteFailure failure;

  @override
  String toString() => 'InviteException(${failure.name})';
}

/// API inviti e scadenza degli account nel plugin.
/// Le chiamate pubbliche lanciano [InviteException]; quelle admin lasciano
/// passare [ApiException] grezza per il contratto di `AdminTabController`.
class InviteApi {
  InviteApi(this._http);

  static const _publicBase = '/WonderFlixWatchParty/Invites/Public';
  static const _adminBase = '/WonderFlixWatchParty/Invites/Admin';

  /// Esiti attesi degli endpoint pubblici (incluso 410 per inviti non validi).
  static const _publicQuiet = {400, 403, 404, 409, 410, 429, 502, 503};

  /// Esiti attesi degli endpoint admin (come `PluginAdminApi._accountQuiet`).
  static const _adminQuiet = {400, 403, 404, 409, ...restartGatewayStatuses};

  final JellyfinHttp _http;

  /// Dettagli pubblici di un link d'invito.
  Future<PublicInvite> getPublicInvite(String code) {
    final encoded = Uri.encodeComponent(code.trim());
    return _callPublic(() async => PublicInvite.fromJson(asJsonMap(
        await _http.get('$_publicBase/$encoded',
            quietStatuses: _publicQuiet))));
  }

  /// Crea un account riscattando il codice d'invito.
  Future<RedeemInviteResult> redeemInvite(
    String code, {
    required String username,
    required String password,
    String? email,
    String? discord,
    required String language,
  }) {
    final encoded = Uri.encodeComponent(code.trim());
    return _callPublic(() async => RedeemInviteResult.fromJson(asJsonMap(
        await _http.post('$_publicBase/$encoded/Redeem',
            body: {
              'Username': username,
              'Password': password,
              'Email': email,
              'Discord': discord,
              'Language': language,
            },
            quietStatuses: _publicQuiet))));
  }

  /// Elenco degli inviti e impostazioni globali (solo admin).
  Future<AdminInvitesOverview> listInvites() async => parseJson(
      await _http.get(_adminBase, quietStatuses: _adminQuiet),
      AdminInvitesOverview.fromJson);

  /// Crea un nuovo invito (solo admin).
  Future<AdminInvite> createInvite(CreateInviteInput input) async => parseJson(
      await _http.post(_adminBase,
          body: input.toJson(), quietStatuses: _adminQuiet),
      AdminInvite.fromJson);

  /// Aggiorna un invito esistente (solo admin).
  Future<AdminInvite> updateInvite(
          String inviteId, UpdateInviteInput input) async =>
      parseJson(
          await _http.put('$_adminBase/${Uri.encodeComponent(inviteId)}',
              body: input.toJson(), quietStatuses: _adminQuiet),
          AdminInvite.fromJson);

  /// Elimina un invito (solo admin).
  Future<void> deleteInvite(String inviteId) async {
    await _http.delete('$_adminBase/${Uri.encodeComponent(inviteId)}',
        quietStatuses: _adminQuiet);
  }

  /// Aggiorna le impostazioni globali degli inviti (solo admin).
  Future<InviteSettings> updateSettings(
          UpdateInviteSettingsInput input) async =>
      parseJson(
          await _http.put('$_adminBase/Settings',
              body: input.toJson(), quietStatuses: _adminQuiet),
          InviteSettings.fromJson);

  /// Imposta o rimuove la scadenza di un utente (solo admin).
  Future<void> setUserExpiry(
    String userId, {
    DateTime? expiresAt,
    bool reEnable = true,
  }) async {
    await _http.put('$_adminBase/Users/${Uri.encodeComponent(userId)}/Expiry',
        body: {
          'ExpiresAt': expiresAt?.toUtc().toIso8601String(),
          'ReEnable': reEnable,
        },
        quietStatuses: _adminQuiet);
  }

  /// Abilita o disattiva un utente (solo admin).
  Future<void> setUserEnabled(String userId, {required bool enabled}) async {
    await _http.put('$_adminBase/Users/${Uri.encodeComponent(userId)}/Enabled',
        body: {'Enabled': enabled}, quietStatuses: _adminQuiet);
  }

  Future<T> _callPublic<T>(Future<T> Function() request) async {
    try {
      return await request();
    } on NotFoundException {
      throw const InviteException(InviteFailure.unavailable);
    } on UnauthorizedException {
      throw const InviteException(InviteFailure.invalid);
    } on ForbiddenException {
      throw const InviteException(InviteFailure.invalid);
    } on ServerErrorException catch (error) {
      throw InviteException(switch ((error.statusCode, _code(error.body))) {
        (400, 'InvalidInvite') => InviteFailure.invalidInvite,
        (400, 'InvalidUsername') => InviteFailure.invalidUsername,
        (400, 'WeakPassword') => InviteFailure.weakPassword,
        (400, 'InvalidEmail') => InviteFailure.invalidEmail,
        (400, 'InvalidDiscord') => InviteFailure.invalidDiscord,
        (400, 'MemberNotFound') => InviteFailure.memberNotFound,
        (409, 'UsernameTaken') => InviteFailure.usernameTaken,
        (409, 'TemplateMissing') => InviteFailure.templateMissing,
        (410, 'InviteExpired') => InviteFailure.inviteExpired,
        (410, 'InviteExhausted') => InviteFailure.inviteExhausted,
        (410, 'InviteRevoked') => InviteFailure.inviteRevoked,
        (400 || 409 || 410, _) => InviteFailure.invalid,
        (429, _) => InviteFailure.rateLimited,
        (502, 'SendFailed') => InviteFailure.sendFailed,
        (503, 'ChannelOff') => InviteFailure.channelOff,
        _ => InviteFailure.network,
      });
    } on ApiException {
      throw const InviteException(InviteFailure.network);
    } on Object catch (error) {
      // Solo il tipo: il messaggio può contenere la risposta.
      _log.info('risposta dell\'invito non valida: ${error.runtimeType}');
      throw const InviteException(InviteFailure.network);
    }
  }

  static String? _code(Object? body) {
    if (body is! Map) return null;
    final code = body['Code'];
    return code is String ? code : null;
  }
}
