using System.Text.Json.Serialization;

namespace Jellyfin.Plugin.WonderFlixWatchParty.Protocol;

/// <summary>Un tipo di notifica push e se l'utente lo riceve.</summary>
public sealed record NotificationTypeDto(
    [property: JsonPropertyName("Type")] string Type,
    [property: JsonPropertyName("Enabled")] bool Enabled);

/// <summary>Risposta di GET Notifications: la chiave VAPID, i tipi che chi chiama può ricevere in ordine e se FCM è attivo.</summary>
public sealed record NotificationsResponse(
    [property: JsonPropertyName("VapidPublicKey")] string VapidPublicKey,
    [property: JsonPropertyName("Types")] IReadOnlyList<NotificationTypeDto> Types,
    [property: JsonPropertyName("FcmAvailable")] bool FcmAvailable = false);

/// <summary>Corpo di POST Notifications/Subscriptions: l'iscrizione del browser (PushSubscription.toJSON) e la lingua.</summary>
public sealed class SubscribeRequest
{
    [JsonPropertyName("Endpoint")]
    public string? Endpoint { get; set; }

    [JsonPropertyName("P256dh")]
    public string? P256dh { get; set; }

    [JsonPropertyName("Auth")]
    public string? Auth { get; set; }

    [JsonPropertyName("Language")]
    public string? Language { get; set; }
}

/// <summary>Corpo di PUT Notifications/Types/{type}.</summary>
public sealed class NotificationTypeRequest
{
    [JsonPropertyName("Enabled")]
    public bool Enabled { get; set; }
}

/// <summary>Corpo di DELETE Notifications/Subscriptions.</summary>
public sealed class UnsubscribeRequest
{
    [JsonPropertyName("Endpoint")]
    public string? Endpoint { get; set; }
}

/// <summary>Corpo di POST Notifications/FcmSubscriptions: il token FCM del dispositivo Android e la lingua.</summary>
public sealed class FcmSubscribeRequest
{
    [JsonPropertyName("Token")]
    public string? Token { get; set; }

    [JsonPropertyName("Language")]
    public string? Language { get; set; }
}

/// <summary>Corpo di DELETE Notifications/FcmSubscriptions.</summary>
public sealed class FcmUnsubscribeRequest
{
    [JsonPropertyName("Token")]
    public string? Token { get; set; }
}
