namespace Jellyfin.Plugin.WonderFlixWatchParty.Hub;

/// <summary>Metadati di un film o episodio letti dalla libreria di Jellyfin per la cronologia.</summary>
public sealed record PlayedLibraryItem(
    Guid ItemId,
    string Kind,
    string Title,
    Guid? SeriesId,
    string? SeriesName,
    Guid? SeasonId,
    int? SeasonNumber,
    int? EpisodeNumber,
    int? ProductionYear,
    long? RuntimeTicks,
    DateTimeOffset? LastPlayedDate,
    int PlayCount,
    string? PrimaryImageTag,
    string? SeriesPrimaryImageTag,
    Guid? BackdropItemId,
    string? BackdropImageTag);

/// <summary>Accesso alla libreria di Jellyfin per la cronologia personale.</summary>
public interface IWatchHistoryLibrary
{
    /// <summary>Film ed episodi reali segnati come visti dall'utente in Jellyfin.</summary>
    IReadOnlyList<PlayedLibraryItem> GetPlayedItems(Guid userId);

    /// <summary>
    /// Metadati degli elementi richiesti che esistono ancora, sono film o
    /// episodi reali e sono visibili all'utente (anche se non più segnati come visti).
    /// </summary>
    IReadOnlyDictionary<Guid, PlayedLibraryItem> GetVisibleItems(Guid userId, IEnumerable<Guid> itemIds);
}
