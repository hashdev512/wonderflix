using System.Text.Json.Serialization;

namespace Jellyfin.Plugin.WonderFlixWatchParty.Protocol;

/// <summary>Corpo degli errori degli endpoint Invites.</summary>
public sealed record InviteErrorDto(
    [property: JsonPropertyName("Code")] string Code);

/// <summary>Dettagli pubblici di un link d'invito (senza etichetta, creatore, modello o riscatti).</summary>
public sealed record PublicInviteDto(
    [property: JsonPropertyName("Code")] string Code,
    [property: JsonPropertyName("LinkExpiresAt")] DateTimeOffset? LinkExpiresAt,
    [property: JsonPropertyName("UserDurationMinutes")] int? UserDurationMinutes,
    [property: JsonPropertyName("Channels")] AccountChannelsDto Channels,
    [property: JsonPropertyName("MinPasswordLength")] int MinPasswordLength);

/// <summary>Corpo di POST Invites/{code}/Redeem.</summary>
public sealed class RedeemInviteRequest
{
    [JsonPropertyName("Username")]
    public string? Username { get; set; }

    [JsonPropertyName("Password")]
    public string? Password { get; set; }

    [JsonPropertyName("Email")]
    public string? Email { get; set; }

    [JsonPropertyName("Discord")]
    public string? Discord { get; set; }

    /// <summary>"it" o "en": la lingua degli eventuali avvisi.</summary>
    [JsonPropertyName("Language")]
    public string? Language { get; set; }
}

/// <summary>Risposta di POST Invites/{code}/Redeem.</summary>
public sealed record RedeemInviteResponse(
    [property: JsonPropertyName("UserId")] string UserId,
    [property: JsonPropertyName("Username")] string Username,
    [property: JsonPropertyName("ExpiresAt")] DateTimeOffset? ExpiresAt);

/// <summary>Un account creato usando un link d'invito.</summary>
public sealed record InviteRedemptionDto(
    [property: JsonPropertyName("UserId")] string UserId,
    [property: JsonPropertyName("Username")] string Username,
    [property: JsonPropertyName("RedeemedAt")] DateTimeOffset RedeemedAt);

/// <summary>Un invito nella vista admin.</summary>
public sealed record AdminInviteDto(
    [property: JsonPropertyName("Id")] string Id,
    [property: JsonPropertyName("Code")] string Code,
    [property: JsonPropertyName("Label")] string? Label,
    [property: JsonPropertyName("CreatedAt")] DateTimeOffset CreatedAt,
    [property: JsonPropertyName("ExpiresAt")] DateTimeOffset? ExpiresAt,
    [property: JsonPropertyName("MaxUses")] int? MaxUses,
    [property: JsonPropertyName("Uses")] int Uses,
    [property: JsonPropertyName("UserDurationMinutes")] int? UserDurationMinutes,
    [property: JsonPropertyName("TemplateUserId")] string? TemplateUserId,
    [property: JsonPropertyName("TemplateUserName")] string? TemplateUserName,
    [property: JsonPropertyName("TemplateMissing")] bool TemplateMissing,
    [property: JsonPropertyName("Revoked")] bool Revoked,
    [property: JsonPropertyName("Status")] string Status,
    [property: JsonPropertyName("RedeemedBy")] IReadOnlyList<InviteRedemptionDto> RedeemedBy);

/// <summary>Impostazioni globali degli inviti nella vista admin.</summary>
public sealed record InviteSettingsDto(
    [property: JsonPropertyName("PublicUrl")] string PublicUrl,
    [property: JsonPropertyName("DefaultTemplateUserId")] string? DefaultTemplateUserId,
    [property: JsonPropertyName("DefaultTemplateUserName")] string? DefaultTemplateUserName,
    [property: JsonPropertyName("DefaultTemplateMissing")] bool DefaultTemplateMissing,
    [property: JsonPropertyName("ExpiryWarningHours")] int ExpiryWarningHours);

/// <summary>Risposta di GET Invites/Admin.</summary>
public sealed record AdminInvitesOverviewDto(
    [property: JsonPropertyName("Invites")] IReadOnlyList<AdminInviteDto> Invites,
    [property: JsonPropertyName("Settings")] InviteSettingsDto Settings);

/// <summary>Corpo di POST Invites/Admin.</summary>
public sealed class CreateInviteRequest
{
    [JsonPropertyName("Code")]
    public string? Code { get; set; }

    [JsonPropertyName("Label")]
    public string? Label { get; set; }

    [JsonPropertyName("ExpiresAt")]
    public DateTimeOffset? ExpiresAt { get; set; }

    [JsonPropertyName("MaxUses")]
    public int? MaxUses { get; set; }

    [JsonPropertyName("UserDurationMinutes")]
    public int? UserDurationMinutes { get; set; }

    [JsonPropertyName("TemplateUserId")]
    public string? TemplateUserId { get; set; }
}

/// <summary>Corpo di PUT Invites/Admin/{id}.</summary>
public sealed class UpdateInviteRequest
{
    [JsonPropertyName("Code")]
    public string? Code { get; set; }

    [JsonPropertyName("Label")]
    public string? Label { get; set; }

    [JsonPropertyName("ExpiresAt")]
    public DateTimeOffset? ExpiresAt { get; set; }

    [JsonPropertyName("MaxUses")]
    public int? MaxUses { get; set; }

    [JsonPropertyName("UserDurationMinutes")]
    public int? UserDurationMinutes { get; set; }

    [JsonPropertyName("TemplateUserId")]
    public string? TemplateUserId { get; set; }

    [JsonPropertyName("Revoked")]
    public bool Revoked { get; set; }
}

/// <summary>Corpo di PUT Invites/Admin/Settings.</summary>
public sealed class UpdateInviteSettingsRequest
{
    [JsonPropertyName("PublicUrl")]
    public string? PublicUrl { get; set; }

    [JsonPropertyName("DefaultTemplateUserId")]
    public string? DefaultTemplateUserId { get; set; }

    [JsonPropertyName("ExpiryWarningHours")]
    public int ExpiryWarningHours { get; set; }
}

/// <summary>Corpo per impostare o rimuovere la scadenza di un utente.</summary>
public sealed class SetUserExpiryRequest
{
    [JsonPropertyName("ExpiresAt")]
    public DateTimeOffset? ExpiresAt { get; set; }

    [JsonPropertyName("ReEnable")]
    public bool ReEnable { get; set; }
}

/// <summary>Corpo per abilitare o disattivare un utente.</summary>
public sealed class SetUserEnabledRequest
{
    [JsonPropertyName("Enabled")]
    public bool Enabled { get; set; }
}
