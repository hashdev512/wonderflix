namespace Jellyfin.Plugin.WonderFlixWatchParty.Protocol;

/// <summary>Costanti del protocollo con l'app (spec E §6.3).</summary>
public static class WatchPartyProtocol
{
    /// <summary>Versione del protocollo: l'app la confronta con la sua.</summary>
    public const int Version = 1;

    /// <summary>
    /// Chiave degli Arguments del GeneralCommand SendString con cui gli
    /// eventi arrivano ai client. Non è "String", che jellyfin-web
    /// scriverebbe nel campo con il focus.
    /// </summary>
    public const string ArgumentKey = "WonderFlixWatchParty";

    /// <summary>Lunghezza massima di un messaggio, in punti di codice (come nell'app).</summary>
    public const int MaxChatLength = 200;

    /// <summary>Nome del client delle app WonderFlix nelle sessioni di Jellyfin.</summary>
    public const string ClientName = "WonderFlix";

    /// <summary>
    /// Funzioni in più rispetto allo spec E, in GET Info (spec F §6.7, spec
    /// G §6.3, spec H §7, spec K §7.1 e §7.2, spec L §7.8, spec M §7.6, spec N §6.6, spec O §6.7, spec P §6.7, spec Q §6.5, spec R §6.5). Il
    /// protocollo resta 1: le app 0.5.x accettano solo quello.
    /// </summary>
    public static readonly IReadOnlyList<string> Features =
        ["friends", "parties", "inbox", "queue", "collections", "avatars", "account", "home", "recommendations", "friendsActivity", "match", "ratings", "reports", "push", AccountAdminLinkFeature, MatchMemberInvitesFeature, WatchHistoryFeature, InvitesFeature, FcmPushFeature];

    /// <summary>Notifiche push Android via Firebase Cloud Messaging: sempre presente.</summary>
    public const string FcmPushFeature = "fcmPush";

    /// <summary>Inviti e scadenza degli account: sempre presente.</summary>
    public const string InvitesFeature = "invites";

    /// <summary>La cronologia personale delle visioni: sempre presente.</summary>
    public const string WatchHistoryFeature = "watchHistory";

    /// <summary>L'admin associa Discord ed email a un utente (spec admin-associa-contatti §4.4): sempre presente.</summary>
    public const string AccountAdminLinkFeature = "accountAdminLink";

    /// <summary>Ogni membro della sala del match invita i suoi amici (spec P §6.5), non solo chi l'ha aperta.</summary>
    public const string MatchMemberInvitesFeature = "matchMemberInvites";

    /// <summary>Le richieste con Seerr (spec I §7.1): in GET Info solo con Seerr configurato.</summary>
    public const string RequestsFeature = "requests";

    /// <summary>GET Requests con il parametro group e il campo Total (spec richieste-ui §4.4): insieme a "requests".</summary>
    public const string RequestsGroupsFeature = "requestsGroups";

    /// <summary>"Serie in arrivo" (spec M §7.6): solo con Sonarr configurato.</summary>
    public const string UpcomingSeriesFeature = "upcomingSeries";

    /// <summary>"Film in arrivo" (spec M §7.6): solo con Radarr configurato.</summary>
    public const string UpcomingMoviesFeature = "upcomingMovies";

    /// <summary>Il calendario delle uscite (spec S §6.4): con Sonarr o Radarr configurato.</summary>
    public const string CalendarFeature = "calendar";

    /// <summary>I download automatici (spec T §8): con Sonarr o Radarr configurato, come il calendario.</summary>
    public const string DownloadsFeature = "downloads";

    /// <summary>Lo spazio del seedbox (spec U §7.4): con Sonarr o Radarr configurato, come i download.</summary>
    public const string SpaceFeature = "space";

    /// <summary>La ricerca di release in background (spec W): con Sonarr o Radarr configurato, come i download.</summary>
    public const string DownloadsSearchJobsFeature = "downloadsSearchJobs";

    /// <summary>Le funzioni di GET Info, con quelle che dipendono dalla configurazione.</summary>
    public static IReadOnlyList<string> FeaturesWith(bool requests, bool upcomingSeries, bool upcomingMovies)
    {
        var features = new List<string>(Features);
        if (requests)
        {
            features.Add(RequestsFeature);
            features.Add(RequestsGroupsFeature);
        }

        if (upcomingSeries)
        {
            features.Add(UpcomingSeriesFeature);
        }

        if (upcomingMovies)
        {
            features.Add(UpcomingMoviesFeature);
        }

        if (upcomingSeries || upcomingMovies)
        {
            features.Add(CalendarFeature);
            features.Add(DownloadsFeature);
            features.Add(SpaceFeature);
            features.Add(DownloadsSearchJobsFeature);
        }

        return features;
    }
}
