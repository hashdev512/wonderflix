using System.Text.Json.Serialization;

namespace Jellyfin.Plugin.WonderFlixWatchParty.Protocol;

/// <summary>Una voce della cronologia personale di visione (da registro o backfill Jellyfin).</summary>
public sealed record WatchHistoryEntryDto(
    [property: JsonPropertyName("EntryId")][property: JsonIgnore(Condition = JsonIgnoreCondition.WhenWritingNull)] string? EntryId,
    [property: JsonPropertyName("ItemId")] string ItemId,
    [property: JsonPropertyName("Kind")] string Kind,
    [property: JsonPropertyName("Title")] string Title,
    [property: JsonPropertyName("SeriesId")][property: JsonIgnore(Condition = JsonIgnoreCondition.WhenWritingNull)] string? SeriesId,
    [property: JsonPropertyName("SeriesName")][property: JsonIgnore(Condition = JsonIgnoreCondition.WhenWritingNull)] string? SeriesName,
    [property: JsonPropertyName("SeasonId")][property: JsonIgnore(Condition = JsonIgnoreCondition.WhenWritingNull)] string? SeasonId,
    [property: JsonPropertyName("SeasonNumber")][property: JsonIgnore(Condition = JsonIgnoreCondition.WhenWritingNull)] int? SeasonNumber,
    [property: JsonPropertyName("EpisodeNumber")][property: JsonIgnore(Condition = JsonIgnoreCondition.WhenWritingNull)] int? EpisodeNumber,
    [property: JsonPropertyName("ProductionYear")][property: JsonIgnore(Condition = JsonIgnoreCondition.WhenWritingNull)] int? ProductionYear,
    [property: JsonPropertyName("RuntimeTicks")][property: JsonIgnore(Condition = JsonIgnoreCondition.WhenWritingNull)] long? RuntimeTicks,
    [property: JsonPropertyName("WatchedAt")][property: JsonIgnore(Condition = JsonIgnoreCondition.WhenWritingNull)] DateTimeOffset? WatchedAt,
    [property: JsonPropertyName("PlayCount")] int PlayCount,
    [property: JsonPropertyName("Source")] string Source,
    [property: JsonPropertyName("IsPlayed")] bool IsPlayed,
    [property: JsonPropertyName("PrimaryImageTag")][property: JsonIgnore(Condition = JsonIgnoreCondition.WhenWritingNull)] string? PrimaryImageTag,
    [property: JsonPropertyName("SeriesPrimaryImageTag")][property: JsonIgnore(Condition = JsonIgnoreCondition.WhenWritingNull)] string? SeriesPrimaryImageTag,
    [property: JsonPropertyName("BackdropItemId")][property: JsonIgnore(Condition = JsonIgnoreCondition.WhenWritingNull)] string? BackdropItemId,
    [property: JsonPropertyName("BackdropImageTag")][property: JsonIgnore(Condition = JsonIgnoreCondition.WhenWritingNull)] string? BackdropImageTag);

/// <summary>Risposta di GET History: pagina corrente e totale delle voci filtrate.</summary>
public sealed record WatchHistoryResponse(
    [property: JsonPropertyName("Entries")] IReadOnlyList<WatchHistoryEntryDto> Entries,
    [property: JsonPropertyName("TotalCount")] int TotalCount);
