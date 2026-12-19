namespace Jellyfin.Plugin.WonderFlixWatchParty.Tests;

/// <summary>Cartella temporanea per un test, cancellata alla fine.</summary>
internal sealed class TempFolder : IDisposable
{
    public string Path { get; } = System.IO.Path.Combine(System.IO.Path.GetTempPath(), "wfwp-" + Guid.NewGuid().ToString("N"));

    /// <summary>Percorso di friends.json in una sottocartella non ancora creata.</summary>
    public string FriendsFile => System.IO.Path.Combine(Path, "WonderFlixWatchParty", "friends.json");

    /// <summary>Percorso di inbox.json, accanto a friends.json.</summary>
    public string InboxFile => System.IO.Path.Combine(Path, "WonderFlixWatchParty", "inbox.json");

    /// <summary>Percorso di contacts.json, accanto a inbox.json.</summary>
    public string ContactsFile => System.IO.Path.Combine(Path, "WonderFlixWatchParty", "contacts.json");

    /// <summary>Percorso di recommendations.json, accanto a inbox.json.</summary>
    public string RecommendationsFile => System.IO.Path.Combine(Path, "WonderFlixWatchParty", "recommendations.json");

    /// <summary>Percorso di ratings.json, accanto a inbox.json.</summary>
    public string RatingsFile => System.IO.Path.Combine(Path, "WonderFlixWatchParty", "ratings.json");

    /// <summary>Percorso di reports.json, accanto a inbox.json.</summary>
    public string ReportsFile => System.IO.Path.Combine(Path, "WonderFlixWatchParty", "reports.json");

    /// <summary>Percorso di activity.json, accanto a inbox.json.</summary>
    public string ActivityFile => System.IO.Path.Combine(Path, "WonderFlixWatchParty", "activity.json");

    /// <summary>Percorso di watch_history.json, accanto a activity.json.</summary>
    public string WatchHistoryFile => System.IO.Path.Combine(Path, "WonderFlixWatchParty", "watch_history.json");

    /// <summary>Percorso di downloads.json, accanto a inbox.json.</summary>
    public string DownloadsFile => System.IO.Path.Combine(Path, "WonderFlixWatchParty", "downloads.json");

    /// <summary>Percorso di space.json, accanto a inbox.json.</summary>
    public string SpaceFile => System.IO.Path.Combine(Path, "WonderFlixWatchParty", "space.json");

    /// <summary>Percorso di notifications.json, accanto a inbox.json.</summary>
    public string NotificationsFile => System.IO.Path.Combine(Path, "WonderFlixWatchParty", "notifications.json");

    /// <summary>Percorso di invites.json, accanto a inbox.json.</summary>
    public string InvitesFile => System.IO.Path.Combine(Path, "WonderFlixWatchParty", "invites.json");

    public void Dispose()
    {
        if (Directory.Exists(Path))
        {
            Directory.Delete(Path, recursive: true);
        }
    }
}
