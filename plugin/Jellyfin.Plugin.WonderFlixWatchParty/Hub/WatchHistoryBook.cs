namespace Jellyfin.Plugin.WonderFlixWatchParty.Hub;

/// <summary>Una visione registrata nella cronologia personale.</summary>
public sealed record WatchHistoryRecord(
    string Id,
    Guid ItemId,
    string Kind,
    Guid? SeriesId,
    DateTimeOffset WatchedAt,
    long? DurationTicks);

/// <summary>
/// La cronologia personale in memoria, strettamente per utente e indipendente
/// da <see cref="ActivityBook.Shares"/>. Non è sicuro tra thread: lo usa solo
/// WatchHistoryService, sotto lock.
/// </summary>
public sealed class WatchHistoryBook
{
    /// <summary>Voci al massimo per utente: oltre esce la più vecchia.</summary>
    public const int MaxEntriesPerUser = 10_000;

    private readonly Dictionary<Guid, List<WatchHistoryRecord>> _users = [];

    /// <summary>
    /// Registra una visione per l'utente. Rifiuta duplicati dello stesso
    /// (utente, elemento) se esiste già una voce entro <paramref name="rewatchCooldown"/>.
    /// Restituisce true se la voce è stata aggiunta.
    /// </summary>
    public bool Record(
        Guid userId,
        Guid itemId,
        string kind,
        Guid? seriesId,
        DateTimeOffset watchedAt,
        long? durationTicks,
        TimeSpan rewatchCooldown)
    {
        if (!_users.TryGetValue(userId, out var entries))
        {
            entries = [];
            _users[userId] = entries;
        }

        if (entries.Any(e => e.ItemId == itemId && (watchedAt - e.WatchedAt).Duration() < rewatchCooldown))
        {
            return false;
        }

        var normalizedDuration = durationTicks is > 0 ? durationTicks : null;
        var normalizedSeries = seriesId is { } sid && sid != Guid.Empty ? sid : (Guid?)null;
        entries.Add(new WatchHistoryRecord(
            Guid.NewGuid().ToString("N"),
            itemId,
            kind,
            normalizedSeries,
            watchedAt,
            normalizedDuration));
        Trim(entries);
        return true;
    }

    /// <summary>Copia delle voci dell'utente.</summary>
    public IReadOnlyList<WatchHistoryRecord> Entries(Guid userId) =>
        _users.TryGetValue(userId, out var entries) ? entries.ToList() : [];

    /// <summary>Toglie una singola voce solo se appartiene all'utente. True se rimossa.</summary>
    public bool RemoveEntry(Guid userId, string entryId)
    {
        if (string.IsNullOrEmpty(entryId) || !_users.TryGetValue(userId, out var entries))
        {
            return false;
        }

        var removed = entries.RemoveAll(e => string.Equals(e.Id, entryId, StringComparison.OrdinalIgnoreCase)) > 0;
        if (entries.Count == 0)
        {
            _users.Remove(userId);
        }

        return removed;
    }

    /// <summary>Toglie tutte le voci dell'utente per quell'elemento. Restituisce quante ne ha tolte.</summary>
    public int RemoveItem(Guid userId, Guid itemId)
    {
        if (!_users.TryGetValue(userId, out var entries))
        {
            return 0;
        }

        var removed = entries.RemoveAll(e => e.ItemId == itemId);
        if (entries.Count == 0)
        {
            _users.Remove(userId);
        }

        return removed;
    }

    /// <summary>Toglie gli utenti che non esistono più. Restituisce quante voci ha tolto.</summary>
    public int PruneDeletedUsers(Func<Guid, bool> userExists)
    {
        var removed = 0;
        foreach (var (userId, entries) in _users.ToList())
        {
            if (!userExists(userId))
            {
                removed += entries.Count;
                _users.Remove(userId);
            }
        }

        return removed;
    }

    /// <summary>Dal file; FormatException se un utente o una voce non è valida.</summary>
    public static WatchHistoryBook FromFile(WatchHistoryFile file)
    {
        var book = new WatchHistoryBook();
        foreach (var (key, value) in file.Users ?? [])
        {
            if (!Guid.TryParse(key, out var userId) || value is null)
            {
                throw new FormatException("cronologia di un utente non valida");
            }

            var entries = new List<WatchHistoryRecord>();
            foreach (var entry in value)
            {
                if (entry is null
                    || string.IsNullOrEmpty(entry.Id)
                    || !Guid.TryParse(entry.ItemId, out var itemId)
                    || entry.Kind is not ("Movie" or "Episode"))
                {
                    throw new FormatException("voce di cronologia non valida");
                }

                Guid? seriesId = null;
                if (entry.SeriesId is not null)
                {
                    if (!Guid.TryParse(entry.SeriesId, out var parsedSeries))
                    {
                        throw new FormatException("serie di cronologia non valida");
                    }

                    seriesId = parsedSeries == Guid.Empty ? null : parsedSeries;
                }

                entries.Add(new WatchHistoryRecord(
                    entry.Id,
                    itemId,
                    entry.Kind,
                    seriesId,
                    entry.WatchedAt,
                    entry.DurationTicks is > 0 ? entry.DurationTicks : null));
            }

            if (entries.Count > 0)
            {
                Trim(entries);
                book._users[userId] = entries;
            }
        }

        return book;
    }

    public WatchHistoryFile ToFile() => new()
    {
        Users = _users.ToDictionary(
            pair => pair.Key.ToString("N"),
            pair => (List<WatchHistoryFileEntry?>?)pair.Value
                .OrderByDescending(e => e.WatchedAt)
                .ThenBy(e => e.Id, StringComparer.Ordinal)
                .Select(e => (WatchHistoryFileEntry?)new WatchHistoryFileEntry
                {
                    Id = e.Id,
                    ItemId = e.ItemId.ToString("N"),
                    Kind = e.Kind,
                    SeriesId = e.SeriesId?.ToString("N"),
                    WatchedAt = e.WatchedAt,
                    DurationTicks = e.DurationTicks,
                })
                .ToList()),
    };

    private static void Trim(List<WatchHistoryRecord> entries)
    {
        while (entries.Count > MaxEntriesPerUser)
        {
            var oldestIndex = 0;
            for (var i = 1; i < entries.Count; i++)
            {
                var candidate = entries[i];
                var oldest = entries[oldestIndex];
                if (candidate.WatchedAt < oldest.WatchedAt
                    || (candidate.WatchedAt == oldest.WatchedAt
                        && string.Compare(candidate.Id, oldest.Id, StringComparison.Ordinal) < 0))
                {
                    oldestIndex = i;
                }
            }

            entries.RemoveAt(oldestIndex);
        }
    }
}
