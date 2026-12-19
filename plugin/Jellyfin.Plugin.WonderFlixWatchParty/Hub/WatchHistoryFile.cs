using System.Text.Json.Serialization;

namespace Jellyfin.Plugin.WonderFlixWatchParty.Hub;

/// <summary>
/// Contenuto di watch_history.json: per ogni utente (id in formato "N"), la
/// lista delle sue visioni registrate. Tutto nullable: un file scritto a mano
/// o rovinato si scopre in <see cref="WatchHistoryBook.FromFile"/>.
/// </summary>
public sealed class WatchHistoryFile
{
    /// <summary>Versione del formato.</summary>
    public const int CurrentVersion = 1;

    [JsonPropertyName("Version")]
    public int Version { get; set; } = CurrentVersion;

    [JsonPropertyName("Users")]
    public Dictionary<string, List<WatchHistoryFileEntry?>?>? Users { get; set; } = [];
}

/// <summary>Una voce della cronologia personale, nel file.</summary>
public sealed class WatchHistoryFileEntry
{
    [JsonPropertyName("Id")]
    public string? Id { get; set; }

    /// <summary>Il film o l'episodio, in formato "N".</summary>
    [JsonPropertyName("ItemId")]
    public string? ItemId { get; set; }

    [JsonPropertyName("Kind")]
    public string? Kind { get; set; }

    /// <summary>La serie di un episodio, in formato "N".</summary>
    [JsonPropertyName("SeriesId")]
    public string? SeriesId { get; set; }

    [JsonPropertyName("WatchedAt")]
    public DateTimeOffset WatchedAt { get; set; }

    [JsonPropertyName("DurationTicks")]
    public long? DurationTicks { get; set; }
}
