using System.Security.Cryptography;
using System.Text.Json.Serialization;
using System.Text.RegularExpressions;

namespace Jellyfin.Plugin.WonderFlixWatchParty.Invites;

/// <summary>
/// Contenuto di invites.json. Le chiavi dei dizionari sono GUID in formato "N".
/// Tutto nullable per intercettare file corrotti o scritti a mano in <see cref="InviteStore.Load"/>.
/// </summary>
public sealed class InviteFile
{
    /// <summary>Versione del formato.</summary>
    public const int CurrentVersion = 1;

    [JsonPropertyName("Version")]
    public int Version { get; set; } = CurrentVersion;

    [JsonPropertyName("Invites")]
    public Dictionary<string, InviteRecord?>? Invites { get; set; } = [];

    [JsonPropertyName("Users")]
    public Dictionary<string, UserExpiryRecord?>? Users { get; set; } = [];
}

/// <summary>Singolo riscatto registrato nello storico di un invito.</summary>
public sealed class InviteRedemption
{
    [JsonPropertyName("UserId")]
    public Guid UserId { get; set; }

    [JsonPropertyName("Username")]
    public string Username { get; set; } = string.Empty;

    [JsonPropertyName("RedeemedAt")]
    public DateTimeOffset RedeemedAt { get; set; }

    public InviteRedemption Copy() => new()
    {
        UserId = UserId,
        Username = Username,
        RedeemedAt = RedeemedAt,
    };
}

/// <summary>Un link d'invito persistito in invites.json.</summary>
public sealed class InviteRecord
{
    [JsonPropertyName("Id")]
    public Guid Id { get; set; }

    [JsonPropertyName("Code")]
    public string Code { get; set; } = string.Empty;

    [JsonPropertyName("Label")]
    [JsonIgnore(Condition = JsonIgnoreCondition.WhenWritingNull)]
    public string? Label { get; set; }

    [JsonPropertyName("CreatedAt")]
    public DateTimeOffset CreatedAt { get; set; }

    [JsonPropertyName("ExpiresAt")]
    [JsonIgnore(Condition = JsonIgnoreCondition.WhenWritingNull)]
    public DateTimeOffset? ExpiresAt { get; set; }

    [JsonPropertyName("MaxUses")]
    [JsonIgnore(Condition = JsonIgnoreCondition.WhenWritingNull)]
    public int? MaxUses { get; set; }

    [JsonPropertyName("Uses")]
    public int Uses { get; set; }

    [JsonPropertyName("UserDurationMinutes")]
    [JsonIgnore(Condition = JsonIgnoreCondition.WhenWritingNull)]
    public int? UserDurationMinutes { get; set; }

    [JsonPropertyName("TemplateUserId")]
    [JsonIgnore(Condition = JsonIgnoreCondition.WhenWritingNull)]
    public Guid? TemplateUserId { get; set; }

    [JsonPropertyName("Revoked")]
    public bool Revoked { get; set; }

    [JsonPropertyName("RedeemedBy")]
    public List<InviteRedemption> RedeemedBy { get; set; } = [];

    /// <summary>Copia profonda comprensiva dello storico <see cref="RedeemedBy"/>.</summary>
    public InviteRecord Copy() => new()
    {
        Id = Id,
        Code = Code,
        Label = Label,
        CreatedAt = CreatedAt,
        ExpiresAt = ExpiresAt,
        MaxUses = MaxUses,
        Uses = Uses,
        UserDurationMinutes = UserDurationMinutes,
        TemplateUserId = TemplateUserId,
        Revoked = Revoked,
        RedeemedBy = [.. (RedeemedBy ?? []).Select(r => r.Copy())],
    };
}

/// <summary>Stato di scadenza di un utente Jellyfin creato tramite invito.</summary>
public sealed class UserExpiryRecord
{
    [JsonPropertyName("UserId")]
    public Guid UserId { get; set; }

    [JsonPropertyName("ExpiresAt")]
    public DateTimeOffset ExpiresAt { get; set; }

    [JsonPropertyName("InviteLabel")]
    [JsonIgnore(Condition = JsonIgnoreCondition.WhenWritingNull)]
    public string? InviteLabel { get; set; }

    [JsonPropertyName("Language")]
    [JsonIgnore(Condition = JsonIgnoreCondition.WhenWritingNull)]
    public string? Language { get; set; }

    [JsonPropertyName("WarningSentAt")]
    [JsonIgnore(Condition = JsonIgnoreCondition.WhenWritingNull)]
    public DateTimeOffset? WarningSentAt { get; set; }

    [JsonPropertyName("AdminWarningSentAt")]
    [JsonIgnore(Condition = JsonIgnoreCondition.WhenWritingNull)]
    public DateTimeOffset? AdminWarningSentAt { get; set; }

    [JsonPropertyName("DisabledAt")]
    [JsonIgnore(Condition = JsonIgnoreCondition.WhenWritingNull)]
    public DateTimeOffset? DisabledAt { get; set; }

    public UserExpiryRecord Copy() => new()
    {
        UserId = UserId,
        ExpiresAt = ExpiresAt,
        InviteLabel = InviteLabel,
        Language = Language,
        WarningSentAt = WarningSentAt,
        AdminWarningSentAt = AdminWarningSentAt,
        DisabledAt = DisabledAt,
    };
}

/// <summary>Costanti, validazione e generazione dei codici d'invito.</summary>
public static partial class InviteRules
{
    public const int MaxLabelLength = 100;
    public const int MinMaxUses = 1;
    public const int MaxMaxUses = 10000;
    public const int MinDurationMinutes = 5;
    public const int MaxDurationMinutes = 5256000;
    public const int MinWarningHours = 0;
    public const int MaxWarningHours = 168;
    public const int RandomCodeLength = 12;
    public const string RandomAlphabet = "abcdefghjkmnpqrstuvwxyz23456789";

    public const string StatusActive = "Active";
    public const string StatusRevoked = "Revoked";
    public const string StatusExpired = "Expired";
    public const string StatusExhausted = "Exhausted";

    /// <summary>Genera un codice casuale crittografico dall'alfabeto privo di caratteri ambigui.</summary>
    public static string GenerateCode() =>
        string.Create(RandomCodeLength, RandomAlphabet, static (span, alphabet) =>
        {
            for (var i = 0; i < span.Length; i++)
            {
                span[i] = alphabet[RandomNumberGenerator.GetInt32(alphabet.Length)];
            }
        });

    /// <summary>Normalizza e valida uno slug d'invito; null se non rispetta il formato.</summary>
    public static string? CleanSlug(string? raw)
    {
        if (string.IsNullOrWhiteSpace(raw))
        {
            return null;
        }

        var trimmed = raw.Trim();
        return SlugPattern().IsMatch(trimmed) ? trimmed : null;
    }

    /// <summary>Normalizza un'etichetta opzionale: vuota diventa null, oltre 100 caratteri fallisce.</summary>
    public static bool TryCleanLabel(string? raw, out string? cleaned)
    {
        if (string.IsNullOrWhiteSpace(raw))
        {
            cleaned = null;
            return true;
        }

        var trimmed = raw.Trim();
        if (trimmed.Length > MaxLabelLength)
        {
            cleaned = null;
            return false;
        }

        cleaned = trimmed;
        return true;
    }

    /// <summary>
    /// Valida l'URL pubblico dell'app: vuoto è valido; altrimenti deve essere assoluto http/https,
    /// senza query, fragment o slash finale (preservando eventuale path come /wonderflix).
    /// </summary>
    public static bool CleanPublicUrl(string? raw, out string cleaned)
    {
        if (string.IsNullOrWhiteSpace(raw))
        {
            cleaned = string.Empty;
            return true;
        }

        var trimmed = raw.Trim();
        if (!Uri.TryCreate(trimmed, UriKind.Absolute, out var uri)
            || (uri.Scheme != Uri.UriSchemeHttp && uri.Scheme != Uri.UriSchemeHttps)
            || string.IsNullOrEmpty(uri.Host))
        {
            cleaned = string.Empty;
            return false;
        }

        cleaned = new UriBuilder(uri)
        {
            UserName = string.Empty,
            Password = string.Empty,
            Query = string.Empty,
            Fragment = string.Empty,
        }.Uri.GetLeftPart(UriPartial.Path).TrimEnd('/');
        return true;
    }

    /// <summary>Analizza l'id dell'utente modello: vuoto restituisce true e null; Guid.Empty o testo invalido falliscono.</summary>
    public static bool ParseTemplateUserId(string? raw, out Guid? userId)
    {
        if (string.IsNullOrWhiteSpace(raw))
        {
            userId = null;
            return true;
        }

        if (Guid.TryParse(raw.Trim(), out var parsed) && parsed != Guid.Empty)
        {
            userId = parsed;
            return true;
        }

        userId = null;
        return false;
    }

    public static int ClampWarningHours(int hours) => Math.Clamp(hours, MinWarningHours, MaxWarningHours);

    public static bool IsValidMaxUses(int? maxUses) =>
        maxUses is null || (maxUses.Value >= MinMaxUses && maxUses.Value <= MaxMaxUses);

    public static bool IsValidDurationMinutes(int? minutes) =>
        minutes is null || (minutes.Value >= MinDurationMinutes && minutes.Value <= MaxDurationMinutes);

    /// <summary>Calcola lo stato effettivo con precedenza Revoked → Expired → Exhausted → Active.</summary>
    public static string ComputeStatus(InviteRecord record, int inFlightUses, DateTimeOffset now)
    {
        if (record.Revoked)
        {
            return StatusRevoked;
        }

        if (record.ExpiresAt is { } expiresAt && expiresAt <= now)
        {
            return StatusExpired;
        }

        if (record.MaxUses is { } maxUses && (long)record.Uses + Math.Max(0, inFlightUses) >= maxUses)
        {
            return StatusExhausted;
        }

        return StatusActive;
    }

    [GeneratedRegex(@"\A[A-Za-z0-9][A-Za-z0-9_-]{2,63}\z")]
    private static partial Regex SlugPattern();
}
