import 'dart:ui' show Locale;

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:intl/intl.dart';

import '../../app/error_text.dart';
import '../../core/jellyfin/api_exception.dart';
import '../../core/jellyfin/jellyfin_http.dart';
import '../../core/social/invite_api.dart';
import '../../core/social/plugin_admin_api.dart';
import '../../l10n/gen/app_localizations.dart';
import '../admin/account_admin_labels.dart';

/// Formatta una durata in forma compatta arrotondata (giorni, ore o minuti).
String formatInviteDuration(AppLocalizations l, Duration duration) {
  final totalMinutes = duration.inMinutes <= 0 ? 1 : duration.inMinutes;
  if (totalMinutes < 60) {
    return l.durationMinutes(totalMinutes);
  }
  if (totalMinutes < 60 * 24) {
    final hours = (totalMinutes / 60).round();
    if (hours >= 24) return l.durationDays(1);
    return l.durationHours(hours);
  }
  final days = (totalMinutes / (60 * 24)).round();
  return l.durationDays(days);
}

/// Formatta una durata espressa in minuti.
String formatInviteDurationMinutes(AppLocalizations l, int minutes) =>
    formatInviteDuration(l, Duration(minutes: minutes));

/// Formatta il tempo mancante fino a [target] rispetto a [now], minimo 1 minuto.
String formatTimeUntil(AppLocalizations l, DateTime target, DateTime now) {
  final remaining = target.difference(now);
  final minutes = remaining.inMinutes < 1 ? 1 : remaining.inMinutes;
  return formatInviteDurationMinutes(l, minutes);
}

/// Data e ora di scadenza nel fuso locale (senza dipendenze aggiuntive).
String formatExpiryDate(DateTime dt, {Locale? locale}) {
  final local = dt.toLocal();
  final tag = locale?.toLanguageTag();
  return '${DateFormat.yMMMd(tag).format(local)}, '
      '${DateFormat.Hm(tag).format(local)}';
}

/// Costruisce l'URL completo di riscatto dell'invito preservando il subpath
/// su web (mai `Uri.base.origin`). Ritorna `null` su desktop senza URL pubblico.
String? buildInviteUrl({
  required String code,
  required String configuredPublicUrl,
  bool isWeb = kIsWeb,
  Uri? baseUri,
}) {
  final encodedCode = Uri.encodeComponent(code.trim());
  final trimmed = configuredPublicUrl.trim();
  if (trimmed.isNotEmpty) {
    final parsed = Uri.tryParse(trimmed);
    if (parsed == null ||
        (parsed.scheme != 'http' && parsed.scheme != 'https') ||
        parsed.host.isEmpty) {
      return null;
    }
    return '${_cleanBase(parsed)}/#/invite/$encodedCode';
  }
  if (!isWeb) return null;
  final resolved = (baseUri ?? Uri.base).resolve('./');
  return '${_cleanBase(resolved)}/#/invite/$encodedCode';
}

String _cleanBase(Uri uri) => Uri(
      scheme: uri.scheme,
      host: uri.host,
      port: uri.hasPort ? uri.port : null,
      path: uri.path,
    ).toString().replaceFirst(RegExp(r'/+$'), '');

/// Testo localizzato per un errore pubblico sugli inviti.
String inviteFailureText(AppLocalizations l, InviteFailure failure) =>
    switch (failure) {
      InviteFailure.unavailable => l.inviteErrorUnavailable,
      InviteFailure.invalidInvite => l.inviteErrorInvalid,
      InviteFailure.inviteExpired => l.inviteErrorExpired,
      InviteFailure.inviteExhausted => l.inviteErrorExhausted,
      InviteFailure.inviteRevoked => l.inviteErrorRevoked,
      InviteFailure.templateMissing => l.inviteErrorTemplateMissing,
      InviteFailure.invalidUsername => l.inviteErrorUsernameInvalid,
      InviteFailure.usernameTaken => l.inviteErrorUsernameTaken,
      InviteFailure.weakPassword => l.accountPasswordTooShort,
      InviteFailure.invalidEmail => l.inviteErrorEmailInvalid,
      InviteFailure.invalidDiscord => l.inviteErrorDiscordInvalid,
      InviteFailure.memberNotFound => l.inviteErrorDiscordNotFound,
      InviteFailure.channelOff => l.inviteErrorChannelOff,
      InviteFailure.sendFailed => l.inviteErrorSendFailed,
      InviteFailure.rateLimited => l.inviteErrorRateLimited,
      InviteFailure.network => l.errorServerUnreachable,
      InviteFailure.invalid => l.errorGeneric,
    };

/// Testo localizzato per un errore admin su inviti o scadenze account.
String inviteAdminErrorText(
  AppLocalizations l,
  Object error, {
  String? userName,
}) =>
    switch ((pluginErrorCode(error), error)) {
      ('CodeTaken', _) => l.adminInviteErrorCodeTaken,
      ('InvalidCode', _) => l.adminInviteErrorCodeInvalid,
      ('InvalidSettings', _) => l.adminInviteErrorInvalidSettings,
      ('TemplateMissing', _) => l.inviteErrorTemplateMissing,
      ('UnknownInvite', _) => l.inviteErrorInvalid,
      ('UnknownUser', _) => l.adminUsersUnknown,
      ('NotAllowed', _) => l.adminUsersErrorNotAllowed,
      (null, ServerErrorException(:final statusCode))
          when restartGatewayStatuses.contains(statusCode) =>
        l.errorServerUnreachable,
      _ => userName != null
          ? accountAdminErrorText(l, error, userName)
          : describeError(l, error),
    };
