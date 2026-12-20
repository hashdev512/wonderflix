namespace Jellyfin.Plugin.WonderFlixWatchParty.Push;

/// <summary>Spedisce notifiche push Android tramite Firebase Cloud Messaging HTTP v1.</summary>
public interface IFcmPushTransport
{
    /// <summary>Indica se la configurazione corrente contiene un service account FCM valido.</summary>
    bool IsConfigured { get; }

    Task<PushResult> SendAsync(string token, string title, string body, string route, string tag, CancellationToken ct);
}
