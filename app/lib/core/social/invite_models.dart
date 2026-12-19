import '../jellyfin/api_exception.dart';
import '../jellyfin/json_fields.dart';
import 'account_models.dart';

/// Campo obbligatorio di una risposta del plugin.
T _required<T>(Map<String, dynamic> json, String key) {
  final value = json[key];
  if (value is! T) throw const ServerErrorException(null);
  return value;
}

/// Data ISO-8601 obbligatoria, normalizzata in UTC.
DateTime _requiredDate(Map<String, dynamic> json, String key) {
  final value = jsonDate(json, key);
  if (value == null) throw const ServerErrorException(null);
  return value.toUtc();
}

/// Stato di un link d'invito (`AdminInviteDto.Status`).
enum InviteStatus {
  active('Active'),
  expired('Expired'),
  exhausted('Exhausted'),
  revoked('Revoked');

  const InviteStatus(this.wire);

  final String wire;

  /// Ripiega su [revoked] per sicurezza se il server manda uno stato ignoto.
  static InviteStatus fromWire(Object? value) =>
      values.firstWhere((s) => s.wire == value, orElse: () => revoked);
}

/// Canali di contatto configurati sul server (`Channels` di `PublicInviteDto`).
class AccountChannels {
  const AccountChannels({
    this.discord = false,
    this.email = false,
  });

  factory AccountChannels.fromJson(Map<String, dynamic> json) =>
      AccountChannels(
        discord: json['Discord'] == true,
        email: json['Email'] == true,
      );

  final bool discord;
  final bool email;

  /// Vero se [channel] è attivo sul server.
  bool isAvailable(AccountChannel channel) => switch (channel) {
        AccountChannel.discord => discord,
        AccountChannel.email => email,
      };
}

/// Dettagli pubblici di un link d'invito (`GET Invites/Public/{code}`).
class PublicInvite {
  const PublicInvite({
    required this.code,
    this.linkExpiresAt,
    this.userDurationMinutes,
    required this.channels,
    required this.minPasswordLength,
  });

  factory PublicInvite.fromJson(Map<String, dynamic> json) {
    final channels = jsonMap(json['Channels']);
    if (channels == null) throw const ServerErrorException(null);
    return PublicInvite(
      code: _required<String>(json, 'Code'),
      linkExpiresAt: jsonDate(json, 'LinkExpiresAt')?.toUtc(),
      userDurationMinutes: jsonInt(json, 'UserDurationMinutes'),
      channels: AccountChannels.fromJson(channels),
      minPasswordLength: _required<int>(json, 'MinPasswordLength'),
    );
  }

  final String code;
  final DateTime? linkExpiresAt;
  final int? userDurationMinutes;
  final AccountChannels channels;
  final int minPasswordLength;
}

/// Risposta di `POST Invites/Public/{code}/Redeem`.
class RedeemInviteResult {
  const RedeemInviteResult({
    required this.userId,
    required this.username,
    this.expiresAt,
  });

  factory RedeemInviteResult.fromJson(Map<String, dynamic> json) =>
      RedeemInviteResult(
        userId: _required<String>(json, 'UserId'),
        username: _required<String>(json, 'Username'),
        expiresAt: jsonDate(json, 'ExpiresAt')?.toUtc(),
      );

  final String userId;
  final String username;
  final DateTime? expiresAt;
}

/// Un account creato con un link d'invito.
class InviteRedemption {
  const InviteRedemption({
    required this.userId,
    required this.username,
    required this.redeemedAt,
  });

  factory InviteRedemption.fromJson(Map<String, dynamic> json) =>
      InviteRedemption(
        userId: _required<String>(json, 'UserId'),
        username: _required<String>(json, 'Username'),
        redeemedAt: _requiredDate(json, 'RedeemedAt'),
      );

  final String userId;
  final String username;
  final DateTime redeemedAt;
}

/// Un invito nella vista admin (`AdminInviteDto`).
class AdminInvite {
  const AdminInvite({
    required this.id,
    required this.code,
    this.label,
    required this.createdAt,
    this.expiresAt,
    this.maxUses,
    required this.uses,
    this.userDurationMinutes,
    this.templateUserId,
    this.templateUserName,
    required this.templateMissing,
    required this.revoked,
    required this.status,
    this.redeemedBy = const [],
  });

  factory AdminInvite.fromJson(Map<String, dynamic> json) {
    final rawRedeemed = json['RedeemedBy'];
    final redeemedBy = switch (rawRedeemed) {
      null => const <InviteRedemption>[],
      final List<dynamic> list => [
          for (final raw in list)
            InviteRedemption.fromJson(
              jsonMap(raw) ?? (throw const ServerErrorException(null)),
            ),
        ],
      _ => throw const ServerErrorException(null),
    };
    return AdminInvite(
      id: _required<String>(json, 'Id'),
      code: _required<String>(json, 'Code'),
      label: jsonString(json, 'Label'),
      createdAt: _requiredDate(json, 'CreatedAt'),
      expiresAt: jsonDate(json, 'ExpiresAt')?.toUtc(),
      maxUses: jsonInt(json, 'MaxUses'),
      uses: _required<int>(json, 'Uses'),
      userDurationMinutes: jsonInt(json, 'UserDurationMinutes'),
      templateUserId: jsonString(json, 'TemplateUserId'),
      templateUserName: jsonString(json, 'TemplateUserName'),
      templateMissing: _required<bool>(json, 'TemplateMissing'),
      revoked: _required<bool>(json, 'Revoked'),
      status: InviteStatus.fromWire(_required<String>(json, 'Status')),
      redeemedBy: redeemedBy,
    );
  }

  final String id;
  final String code;
  final String? label;
  final DateTime createdAt;
  final DateTime? expiresAt;
  final int? maxUses;
  final int uses;
  final int? userDurationMinutes;
  final String? templateUserId;
  final String? templateUserName;
  final bool templateMissing;
  final bool revoked;
  final InviteStatus status;
  final List<InviteRedemption> redeemedBy;
}

/// Impostazioni globali degli inviti (`InviteSettingsDto`).
class InviteSettings {
  const InviteSettings({
    required this.publicUrl,
    this.defaultTemplateUserId,
    this.defaultTemplateUserName,
    required this.defaultTemplateMissing,
    required this.expiryWarningHours,
  });

  factory InviteSettings.fromJson(Map<String, dynamic> json) => InviteSettings(
        publicUrl: _required<String>(json, 'PublicUrl'),
        defaultTemplateUserId: jsonString(json, 'DefaultTemplateUserId'),
        defaultTemplateUserName: jsonString(json, 'DefaultTemplateUserName'),
        defaultTemplateMissing: _required<bool>(json, 'DefaultTemplateMissing'),
        expiryWarningHours: _required<int>(json, 'ExpiryWarningHours'),
      );

  final String publicUrl;
  final String? defaultTemplateUserId;
  final String? defaultTemplateUserName;
  final bool defaultTemplateMissing;
  final int expiryWarningHours;
}

/// Risposta di `GET Invites/Admin` (`AdminInvitesOverviewDto`).
class AdminInvitesOverview {
  const AdminInvitesOverview({
    required this.invites,
    required this.settings,
  });

  factory AdminInvitesOverview.fromJson(Map<String, dynamic> json) {
    final rawInvites = json['Invites'];
    final rawSettings = jsonMap(json['Settings']);
    if (rawInvites is! List || rawSettings == null) {
      throw const ServerErrorException(null);
    }
    return AdminInvitesOverview(
      invites: [
        for (final raw in rawInvites)
          AdminInvite.fromJson(
            jsonMap(raw) ?? (throw const ServerErrorException(null)),
          ),
      ],
      settings: InviteSettings.fromJson(rawSettings),
    );
  }

  final List<AdminInvite> invites;
  final InviteSettings settings;
}

/// Corpo di `POST Invites/Admin`.
class CreateInviteInput {
  const CreateInviteInput({
    this.code,
    this.label,
    this.expiresAt,
    this.maxUses,
    this.userDurationMinutes,
    this.templateUserId,
  });

  final String? code;
  final String? label;
  final DateTime? expiresAt;
  final int? maxUses;
  final int? userDurationMinutes;
  final String? templateUserId;

  Map<String, dynamic> toJson() => {
        'Code': code,
        'Label': label,
        'ExpiresAt': expiresAt?.toUtc().toIso8601String(),
        'MaxUses': maxUses,
        'UserDurationMinutes': userDurationMinutes,
        'TemplateUserId': templateUserId,
      };
}

/// Corpo di `PUT Invites/Admin/{id}`.
class UpdateInviteInput {
  const UpdateInviteInput({
    required this.code,
    this.label,
    this.expiresAt,
    this.maxUses,
    this.userDurationMinutes,
    this.templateUserId,
    required this.revoked,
  });

  final String code;
  final String? label;
  final DateTime? expiresAt;
  final int? maxUses;
  final int? userDurationMinutes;
  final String? templateUserId;
  final bool revoked;

  Map<String, dynamic> toJson() => {
        'Code': code,
        'Label': label,
        'ExpiresAt': expiresAt?.toUtc().toIso8601String(),
        'MaxUses': maxUses,
        'UserDurationMinutes': userDurationMinutes,
        'TemplateUserId': templateUserId,
        'Revoked': revoked,
      };
}

/// Corpo di `PUT Invites/Admin/Settings`.
class UpdateInviteSettingsInput {
  const UpdateInviteSettingsInput({
    this.publicUrl,
    this.defaultTemplateUserId,
    required this.expiryWarningHours,
  });

  final String? publicUrl;
  final String? defaultTemplateUserId;
  final int expiryWarningHours;

  Map<String, dynamic> toJson() => {
        'PublicUrl': publicUrl,
        'DefaultTemplateUserId': defaultTemplateUserId,
        'ExpiryWarningHours': expiryWarningHours,
      };
}
