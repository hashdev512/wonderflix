using Jellyfin.Plugin.WonderFlixWatchParty.Protocol;
using Microsoft.Extensions.Logging;

namespace Jellyfin.Plugin.WonderFlixWatchParty.Hub;

/// <summary>Un resoconto di riproduzione rilevante per la cronologia personale.</summary>
public sealed record WatchHistoryReport(
    string SessionId,
    Guid UserId,
    Guid ItemId,
    string Kind,
    Guid? SeriesId,
    long PositionTicks,
    long? RuntimeTicks,
    bool Completed,
    DateTimeOffset LastCheckIn);

/// <summary>
/// Cronologia personale di visione: registra le visioni da qualsiasi client
/// Jellyfin indipendentemente da <see cref="ActivityBook.Shares"/>, le unisce
/// con gli elementi segnati come visti in Jellyfin e gestisce cancellazioni e
/// pulizia. Sicuro tra thread.
/// </summary>
public sealed class WatchHistoryService(
    WatchHistoryStore store,
    IWatchHistoryLibrary library,
    IUserDirectory users,
    ISessionDirectory sessions,
    TimeProvider time,
    ILogger<WatchHistoryService> logger)
{
    public const double ProgressThreshold = 0.85;
    public const double StopThreshold = 0.80;
    public static readonly TimeSpan FallbackMinWatch = TimeSpan.FromMinutes(5);
    public static readonly TimeSpan MaxReportAge = TimeSpan.FromMinutes(1);
    public static readonly TimeSpan RewatchCooldown = TimeSpan.FromMinutes(15);
    public static readonly TimeSpan BackfillTolerance = TimeSpan.FromMinutes(10);
    public const int DefaultLimit = 500;
    public const int MaxLimit = 2000;

    private readonly Lock _lock = new();
    private readonly HashSet<(string SessionId, Guid ItemId)> _recorded = [];
    private WatchHistoryBook? _book;

    // Solo sotto _lock. Il file si legge alla prima occasione.
    private WatchHistoryBook Book
    {
        get
        {
            if (_book is null)
            {
                _book = store.Load();
                logger.LogInformation("Cronologia visioni in {Path}", store.FilePath);
            }

            return _book;
        }
    }

    /// <summary>Legge subito il file (all'avvio del plugin): eventuali problemi finiscono nel log.</summary>
    public void Load()
    {
        lock (_lock)
        {
            _ = Book;
        }
    }

    /// <summary>
    /// Registra una visione su Completed oppure su un resoconto fresco oltre
    /// l'85% (progresso) o l'80% (stop); senza durata nota basta
    /// <see cref="FallbackMinWatch"/>. Deduplica per sessione e elemento.
    /// </summary>
    public void Report(WatchHistoryReport report, bool stopped)
    {
        var now = time.GetUtcNow();
        var fresh = now - report.LastCheckIn <= MaxReportAge;
        var watched = report.Completed || (fresh && MeetsThreshold(report, stopped));
        lock (_lock)
        {
            var key = (report.SessionId, report.ItemId);
            var already = _recorded.Contains(key);
            if (stopped)
            {
                _recorded.RemoveWhere(r => r.SessionId == report.SessionId);
            }

            if (already || !watched)
            {
                return;
            }

            if (!stopped)
            {
                _recorded.Add(key);
            }

            if (Book.Record(report.UserId, report.ItemId, report.Kind, report.SeriesId, now, report.RuntimeTicks, RewatchCooldown))
            {
                Persist();
                logger.LogDebug("Cronologia: {ItemId} registrato per {UserId}", Id(report.ItemId), report.UserId);
            }
        }
    }

    /// <summary>
    /// Cronologia unita (registro + backfill Jellyfin) filtrata per tipo,
    /// ordinata per data decrescente (voci senza data in fondo per titolo) e
    /// paginata.
    /// </summary>
    public WatchHistoryResponse GetHistory(Guid callerId, string? kindFilter, int startIndex, int limit)
    {
        IReadOnlyList<WatchHistoryRecord> records;
        lock (_lock)
        {
            records = Book.Entries(callerId);
        }

        // Fuori dal lock: domande alla libreria.
        var playedById = new Dictionary<Guid, PlayedLibraryItem>();
        foreach (var item in library.GetPlayedItems(callerId))
        {
            if (!playedById.TryGetValue(item.ItemId, out var existing)
                || (item.LastPlayedDate is { } d && (existing.LastPlayedDate is null || d > existing.LastPlayedDate)))
            {
                playedById[item.ItemId] = item;
            }
        }

        var missingIds = records.Select(r => r.ItemId).Where(id => !playedById.ContainsKey(id)).Distinct().ToList();
        var visibleItems = missingIds.Count == 0
            ? new Dictionary<Guid, PlayedLibraryItem>()
            : new Dictionary<Guid, PlayedLibraryItem>(library.GetVisibleItems(callerId, missingIds));

        var logCountByItem = new Dictionary<Guid, int>();
        var latestLogByItem = new Dictionary<Guid, DateTimeOffset>();
        foreach (var record in records)
        {
            logCountByItem[record.ItemId] = logCountByItem.GetValueOrDefault(record.ItemId) + 1;
            if (!latestLogByItem.TryGetValue(record.ItemId, out var latest) || record.WatchedAt > latest)
            {
                latestLogByItem[record.ItemId] = record.WatchedAt;
            }
        }

        var merged = new List<WatchHistoryEntryDto>();
        foreach (var record in records)
        {
            var isPlayed = playedById.TryGetValue(record.ItemId, out var meta);
            if (!isPlayed && !visibleItems.TryGetValue(record.ItemId, out meta))
            {
                continue;
            }

            var playCount = Math.Max(logCountByItem[record.ItemId], isPlayed ? meta!.PlayCount : 0);
            merged.Add(ToDto(
                entryId: record.Id,
                meta: meta!,
                runtimeTicks: meta!.RuntimeTicks ?? record.DurationTicks,
                watchedAt: record.WatchedAt,
                playCount: playCount,
                source: "log",
                isPlayed: isPlayed));
        }

        foreach (var played in playedById.Values)
        {
            if (latestLogByItem.TryGetValue(played.ItemId, out var latestLogWatchedAt))
            {
                if (played.LastPlayedDate is not { } lastPlayed || lastPlayed <= latestLogWatchedAt + BackfillTolerance)
                {
                    continue;
                }
            }

            merged.Add(ToDto(
                entryId: null,
                meta: played,
                runtimeTicks: played.RuntimeTicks,
                watchedAt: played.LastPlayedDate,
                playCount: Math.Max(1, played.PlayCount),
                source: "jellyfin",
                isPlayed: true));
        }

        var normalizedKind = NormalizeKind(kindFilter);
        var filtered = normalizedKind is null
            ? merged
            : merged.Where(e => string.Equals(e.Kind, normalizedKind, StringComparison.Ordinal)).ToList();

        var ordered = filtered
            .OrderBy(e => e.WatchedAt is null)
            .ThenByDescending(e => e.WatchedAt)
            .ThenBy(e => e.WatchedAt is null ? e.Title : string.Empty, StringComparer.OrdinalIgnoreCase)
            .ThenBy(e => e.ItemId, StringComparer.Ordinal)
            .ThenBy(e => e.EntryId, StringComparer.Ordinal)
            .ToList();

        var totalCount = ordered.Count;
        var offset = Math.Max(0, startIndex);
        var count = Math.Clamp(limit, 1, MaxLimit);
        var slice = offset >= totalCount ? [] : ordered.Skip(offset).Take(count).ToList();
        return new WatchHistoryResponse(slice, totalCount);
    }

    /// <summary>Toglie una singola voce del registro di chi chiama.</summary>
    public bool RemoveEntry(Guid callerId, string entryId)
    {
        lock (_lock)
        {
            if (!Book.RemoveEntry(callerId, entryId))
            {
                return false;
            }

            Persist();
            return true;
        }
    }

    /// <summary>Toglie tutte le voci del registro di chi chiama per quell'elemento.</summary>
    public int RemoveItem(Guid callerId, Guid itemId)
    {
        lock (_lock)
        {
            var removed = Book.RemoveItem(callerId, itemId);
            if (removed > 0)
            {
                Persist();
            }

            return removed;
        }
    }

    /// <summary>Rimuove sessioni terminate da _recorded e utenti cancellati dal registro.</summary>
    public int Cleanup()
    {
        lock (_lock)
        {
            _recorded.RemoveWhere(r => !sessions.Exists(r.SessionId));
            var removed = Book.PruneDeletedUsers(userId => users.GetUser(userId) is not null);
            if (removed > 0)
            {
                Persist();
            }

            return removed;
        }
    }

    private static bool MeetsThreshold(WatchHistoryReport report, bool stopped)
    {
        if (report.RuntimeTicks is { } runtime && runtime > 0)
        {
            var threshold = stopped ? StopThreshold : ProgressThreshold;
            return (double)report.PositionTicks / runtime >= threshold;
        }

        return report.PositionTicks >= FallbackMinWatch.Ticks;
    }

    private static string? NormalizeKind(string? kindFilter)
    {
        if (string.IsNullOrEmpty(kindFilter) || string.Equals(kindFilter, "all", StringComparison.OrdinalIgnoreCase))
        {
            return null;
        }

        if (string.Equals(kindFilter, "movie", StringComparison.OrdinalIgnoreCase))
        {
            return "Movie";
        }

        if (string.Equals(kindFilter, "episode", StringComparison.OrdinalIgnoreCase))
        {
            return "Episode";
        }

        return kindFilter;
    }

    private static WatchHistoryEntryDto ToDto(
        string? entryId,
        PlayedLibraryItem meta,
        long? runtimeTicks,
        DateTimeOffset? watchedAt,
        int playCount,
        string source,
        bool isPlayed) => new(
        entryId,
        Id(meta.ItemId),
        meta.Kind,
        meta.Title,
        meta.SeriesId is { } sid ? Id(sid) : null,
        meta.SeriesName,
        meta.SeasonId is { } sea ? Id(sea) : null,
        meta.SeasonNumber,
        meta.EpisodeNumber,
        meta.ProductionYear,
        runtimeTicks,
        watchedAt,
        playCount,
        source,
        isPlayed,
        meta.PrimaryImageTag,
        meta.SeriesPrimaryImageTag,
        meta.BackdropItemId is { } bid ? Id(bid) : null,
        meta.BackdropImageTag);

    // Solo sotto _lock. Un errore di disco non annulla il cambio in memoria.
    private void Persist()
    {
        try
        {
            store.Save(Book);
        }
        catch (Exception ex) when (ex is IOException or UnauthorizedAccessException)
        {
            logger.LogWarning(ex, "Cronologia visioni non salvata in {Path}", store.FilePath);
        }
    }

    private static string Id(Guid id) => id.ToString("N");
}
