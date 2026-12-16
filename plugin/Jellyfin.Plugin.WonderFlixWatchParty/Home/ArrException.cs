namespace Jellyfin.Plugin.WonderFlixWatchParty.Home;

/// <summary>Perché una chiamata a Sonarr o Radarr non è riuscita (spec M §7.4).</summary>
public enum ArrError
{
    /// <summary>Indirizzo o chiave mancanti nella configurazione.</summary>
    NotConfigured,

    /// <summary>Chiave rifiutata (401 o 403).</summary>
    Unauthorized,

    /// <summary>Irraggiungibile, lento, o con una risposta inattesa (404, 5xx, redirect, non JSON).</summary>
    Unreachable,
}

/// <summary>Errore di Sonarr o Radarr già classificato. Il messaggio non contiene mai la chiave.</summary>
public sealed class ArrException : Exception
{
    public ArrException(ArrError error, Exception? inner = null, int? status = null)
        : base("Sonarr/Radarr: " + error, inner)
    {
        Error = error;
        Status = status;
    }

    public ArrError Error { get; }

    /// <summary>Lo stato HTTP di una risposta non riuscita; null per rete e timeout (spec T §6).</summary>
    public int? Status { get; }

    /// <summary>Nessuna risposta entro l'attesa massima: Radarr/Sonarr possono stare ancora lavorando.</summary>
    public bool TimedOut { get; init; }

    /// <summary>Un 404 leggendo proprio il titolo (film, episodio o serie): in Radarr/Sonarr non c'è più. Mai per un 404 di altre chiamate.</summary>
    public bool TitleGone { get; init; }
}

/// <summary>I codici di "Error" nelle risposte di Upcoming (spec M §7.4; decisione 1 del piano 19a).</summary>
public static class UpcomingErrors
{
    public const string NotConfigured = "NotConfigured";

    public const string Unauthorized = "Unauthorized";

    public const string Unreachable = "Unreachable";

    public static string Code(ArrError error) => error switch
    {
        ArrError.NotConfigured => NotConfigured,
        ArrError.Unauthorized => Unauthorized,
        _ => Unreachable,
    };
}
