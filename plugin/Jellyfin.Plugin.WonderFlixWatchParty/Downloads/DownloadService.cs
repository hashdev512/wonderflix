using System.Globalization;
using Jellyfin.Plugin.WonderFlixWatchParty.Home;
using Jellyfin.Plugin.WonderFlixWatchParty.Hub;
using Jellyfin.Plugin.WonderFlixWatchParty.Protocol;
using Jellyfin.Plugin.WonderFlixWatchParty.Space;
using Microsoft.Extensions.Logging;
using Microsoft.Extensions.Logging.Abstractions;

namespace Jellyfin.Plugin.WonderFlixWatchParty.Downloads;

/// <summary>Esito di un giro (spec T §5): ricerche fatte, release scaricate e l'errore di ciascun servizio.</summary>
public sealed record CycleReport(int Searched, int Grabbed, string? SonarrError, string? RadarrError);

/// <summary>
/// I download automatici (spec T §5): il giro che sceglie i titoli da seguire,
/// segue la coda di Radarr e Sonarr e cerca quelli che mancano (DownloadService.Search.cs).
/// Stato in <see cref="DownloadBook"/>, su disco con <see cref="DownloadStore"/>. Sicuro tra
/// thread: il libro sta sotto un lock che non resta mai preso durante una chiamata a Radarr o Sonarr.
/// </summary>
public sealed partial class DownloadService(
    IArrClient arr,
    IArrSettings arrSettings,
    IDownloadSettings settings,
    DownloadStore store,
    TimeProvider time,
    ILogger<DownloadService> logger,
    AdminAlerts? alerts = null,
    IQbitClient? qbit = null,
    IReleaseFinder? finder = null)
{
    /// <summary>Un giro ogni tanto (decisione 7).</summary>
    public static readonly TimeSpan CycleInterval = TimeSpan.FromMinutes(15);

    /// <summary>Quanto la panoramica aspetta i download senza titolo: dopo, la sezione arriva al poll seguente.</summary>
    public static readonly TimeSpan UnknownReadLimit = TimeSpan.FromSeconds(3);

    /// <summary>Ricerche al massimo in un giro (decisione 7).</summary>
    public const int MaxSearchesPerCycle = 10;

    /// <summary>Pausa tra una ricerca e l'altra, per non martellare gli indexer (decisione 7).</summary>
    public static readonly TimeSpan PauseBetweenSearches = TimeSpan.FromSeconds(10);

    /// <summary>Ogni quanto si rifà l'elenco da ripassare (decisione 7).</summary>
    public static readonly TimeSpan ReviewInterval = TimeSpan.FromHours(24);

    /// <summary>Dopo un'approvazione: il tempo che Seerr aggiunga il titolo a Radarr/Sonarr (decisione 7).</summary>
    public static readonly TimeSpan NudgeDelay = TimeSpan.FromMinutes(1);

    /// <summary>Dopo un "Aggiorna ora" o un "Scarica subito": l'admin aspetta, il giro riparte presto.</summary>
    public static readonly TimeSpan UrgentNudgeDelay = TimeSpan.FromSeconds(5);

    // Lo stato di un elemento della coda che aspetta l'admin (spec T §2).
    private const string ImportBlockedState = "importBlocked";

    private const string ImportPendingState = "importPending";

    // Status e trackedDownloadState di un elemento che sta scaricando: solo lui può essere fermo.
    private const string DownloadingState = "downloading";

    // Status di un torrent senza connessioni (stalledDL di qBittorrent, visto su Sonarr): scarica, ma niente (ruling 11).
    private const string WarningStatus = "warning";

    // Lo stato che l'avanzamento mostra a un torrent fermo sui metadati (non esiste nella coda).
    private const string MetadataStatus = "metadata";

    // Senza finder (i test) la ricerca di sempre di Sonarr/Radarr.
    private readonly IReleaseFinder _finder = finder ?? new ReleaseFinder(arr, null, arrSettings, NullLogger<ReleaseFinder>.Instance, null, time);

    private readonly Lock _lock = new();
    private DownloadBook? _book;
    private (string? Sonarr, string? Radarr) _lastErrors;

    // L'avanzamento dalla coda per la panoramica: una lettura al minuto per servizio.
    private readonly ArrReadCache<IReadOnlyDictionary<string, DownloadProgressDto>> _queues = new(time, 2, logger, TimeSpan.FromMinutes(1));

    // I download senza titolo per la panoramica: una lettura al minuto per servizio.
    private readonly ArrReadCache<IReadOnlyList<UnknownDownloadDto>> _unknown = new(time, 2, logger, TimeSpan.FromMinutes(1));

    /// <summary>Pausa tra le ricerche; i test la mettono a zero.</summary>
    internal TimeSpan Pause { get; init; } = PauseBetweenSearches;

    /// <summary>Qualcuno chiede un giro presto (SearchNow, un'approvazione); lo ascolta il servizio in background.</summary>
    public event Action? Nudged;

    /// <summary>Gli errori dell'ultimo giro, per la panoramica.</summary>
    internal (string? Sonarr, string? Radarr) LastErrors
    {
        get
        {
            lock (_lock)
            {
                return _lastErrors;
            }
        }
    }

    // Solo sotto _lock. Il file si legge alla prima occasione.
    private DownloadBook Book
    {
        get
        {
            if (_book is null)
            {
                _book = store.Load();
                logger.LogInformation("Download automatici in {Path}", store.FilePath);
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

    /// <summary>Chiede un giro presto.</summary>
    public void Nudge() => Nudged?.Invoke();

    /// <summary>
    /// Un giro (spec T §5): legge Radarr e Sonarr, poi aggiorna le voci sotto il lock e
    /// salva. Un servizio non configurato o che non risponde lascia le sue voci come sono.
    /// Spento (ruling 12): segue solo le voci che ci sono già, senza crearne, cercare o togliere download fermi.
    /// </summary>
    public async Task<CycleReport> RunCycleAsync(CancellationToken cancellationToken)
    {
        // Un Rush arrivato prima di adesso è già nelle voci che questo giro legge: la richiesta di fermarsi vale solo da qui.
        // Un Refresh arrivato durante le letture resta per il giro dopo, a meno che questo non fosse già un Refresh:
        // a fine giro azzera il flag, e quel Refresh si perde (le sue letture, forse, erano già fatte).
        bool refreshing;
        lock (_lock)
        {
            _rushRequested = false;
            refreshing = _refreshPending;
        }

        var enabled = settings.Enabled;
        var radarr = await ReadAsync(ArrKind.Radarr, ReadRadarrAsync, cancellationToken).ConfigureAwait(false);
        var sonarr = await ReadAsync(ArrKind.Sonarr, ReadSonarrAsync, cancellationToken).ConfigureAwait(false);
        var torrents = await ReadDirectTorrentsAsync(cancellationToken).ConfigureAwait(false);

        var now = time.GetUtcNow();
        var stalled = new List<(ArrKind Kind, int QueueId, string Key)>();
        var checks = new List<UpgradeCheck>();
        var imports = new List<ManualImport>();
        var views = new Dictionary<ArrKind, ArrView>();
        List<(string Key, string Hash, QbitTorrent Torrent)> finished;
        bool rushedRows;
        lock (_lock)
        {
            // Prima di Apply: una voce il cui torrent è sparito torna da cercare come le altre.
            finished = ApplyDirect(torrents, now);

            if (radarr.Value is { } movies)
            {
                Apply(ArrKind.Radarr, movies, now, enabled, stalled, checks, imports);
                views[ArrKind.Radarr] = movies;
            }

            if (sonarr.Value is { } episodes)
            {
                var view = GroupSeasons(episodes, now, enabled);
                Apply(ArrKind.Sonarr, view, now, enabled, stalled, checks, imports);
                views[ArrKind.Sonarr] = view;
            }

            if (refreshing)
            {
                _refreshPending = false;
            }

            rushedRows = Book.Entries.Any(e => e.RushAt is not null && CanRush(e) && IsDue(e, views, now));
        }

        var errors = new Dictionary<ArrKind, string?> { [ArrKind.Radarr] = radarr.Error, [ArrKind.Sonarr] = sonarr.Error };
        var (searched, grabbed) = (0, 0);
        try
        {
            foreach (var (kind, queueId, key) in stalled)
            {
                await RemoveStalledAsync(kind, queueId, key, cancellationToken).ConfigureAwait(false);
            }

            foreach (var import in imports)
            {
                await ImportByHandAsync(import, cancellationToken).ConfigureAwait(false);
            }

            foreach (var (key, hash, torrent) in finished)
            {
                await ImportDirectAsync(key, hash, torrent).ConfigureAwait(false);
            }

            foreach (var check in checks)
            {
                await ConfirmUpgradeAsync(check, cancellationToken).ConfigureAwait(false);
            }

            // "Aggiorna ora" rilegge soltanto, salvo una riga con la precedenza.
            if (enabled && (!refreshing || rushedRows))
            {
                (searched, grabbed) = await SearchDueAsync(views, errors, cancellationToken).ConfigureAwait(false);
            }
        }
        finally
        {
            // Anche se il giro si interrompe a metà: i download già partiti non vanno persi.
            lock (_lock)
            {
                _lastErrors = (errors[ArrKind.Sonarr], errors[ArrKind.Radarr]);
                Book.Prune(now);

                // Coda vuota: la prossima ondata riparte da 0.
                if (Backlog(time.GetUtcNow()) == 0)
                {
                    _autoSearched = 0;
                }

                // Sotto il lock come gli altri store: il libro non è sicuro tra thread e la scrittura è breve.
                store.Save(Book);
            }
        }

        return new CycleReport(searched, grabbed, errors[ArrKind.Sonarr], errors[ArrKind.Radarr]);
    }

    // Quello che un servizio dice di un titolo, già nella forma di una voce.
    private sealed record ArrTitle(
        string Key,
        string Kind,
        string Title,
        string? PosterUrl,
        int ProfileId,
        int RuntimeMinutes,
        DateTimeOffset? AvailableSince,
        bool Monitored,
        bool Followed,
        bool Wanted,
        bool HasFile,
        int FileId = 0,
        int SeriesId = 0,
        int EpisodeNumber = 0,
        IReadOnlyList<int>? Tags = null);

    // La lettura di un servizio: i suoi titoli per chiave e la coda per chiave.
    // AbsentHasFile: Sonarr toglie dai mancanti un episodio appena ha il file.
    // Solo Sonarr: le stagioni con episodi mancanti e la coda di ogni stagione (DownloadService.Seasons.cs).
    private sealed record ArrView(
        IReadOnlyDictionary<string, ArrTitle> Titles,
        IReadOnlyDictionary<string, ArrQueueItem> Queue,
        bool AbsentHasFile,
        IReadOnlyDictionary<string, ArrSeason>? Seasons = null,
        IReadOnlyDictionary<string, IReadOnlyList<ArrQueueItem>>? SeasonQueue = null);

    private async Task<(T? Value, string? Error)> ReadAsync<T>(
        ArrKind kind, Func<CancellationToken, Task<T>> read, CancellationToken cancellationToken)
        where T : class?
    {
        if (!arrSettings.Endpoint(kind).IsConfigured)
        {
            return (null, UpcomingErrors.NotConfigured);
        }

        try
        {
            return (await read(cancellationToken).ConfigureAwait(false), null);
        }
        catch (ArrException ex)
        {
            logger.LogWarning("Download automatici: {Kind} non ha risposto ({Error})", kind, ex.Error);
            return (null, UpcomingErrors.Code(ex.Error));
        }
        catch (Exception ex) when (!cancellationToken.IsCancellationRequested)
        {
            logger.LogWarning(ex, "Download automatici: errore leggendo {Kind}", kind);
            return (null, UpcomingErrors.Unreachable);
        }
    }

    private async Task<ArrView> ReadRadarrAsync(CancellationToken cancellationToken)
    {
        // Prima la coda: un import che finisce tra le due letture sembra così ancora in coda, mai fallito.
        var queue = await arr.GetQueueAsync(ArrKind.Radarr, cancellationToken).ConfigureAwait(false);
        var movies = await arr.GetLibraryMoviesAsync(cancellationToken).ConfigureAwait(false);
        var titles = movies.OfType<RadarrMovie>().Select(MovieTitleOf);
        return new ArrView(
            ByKey(titles, t => t.Key),
            ByKey(queue.OfType<ArrQueueItem>().Where(q => q.MovieId > 0), q => Key(DownloadKinds.Movie, q.MovieId!.Value)),
            AbsentHasFile: false);
    }

    private async Task<ArrView> ReadSonarrAsync(CancellationToken cancellationToken)
    {
        var queue = await arr.GetQueueAsync(ArrKind.Sonarr, cancellationToken).ConfigureAwait(false);
        var missing = await arr.GetMissingEpisodesAsync(cancellationToken).ConfigureAwait(false);
        var now = time.GetUtcNow();
        var episodes = missing.OfType<SonarrEpisode>().ToList();
        var titles = ByKey(episodes.Select(e => EpisodeTitleOf(e, now)), t => t.Key);
        var records = queue.OfType<ArrQueueItem>().ToList();
        return new ArrView(
            titles,
            ByKey(records.Where(q => q.EpisodeId > 0), q => Key(DownloadKinds.Episode, q.EpisodeId!.Value)),
            AbsentHasFile: true,
            await ReadSeasonsAsync(episodes, titles, now, cancellationToken).ConfigureAwait(false),
            SeasonQueueOf(records));
    }

    private static ArrTitle MovieTitleOf(RadarrMovie m) => new(
        Key(DownloadKinds.Movie, m.Id),
        DownloadKinds.Movie,
        string.Create(CultureInfo.InvariantCulture, $"{m.Title} ({m.Year})"),
        Poster(m.Images),
        m.QualityProfileId,
        m.Runtime,
        null,
        m.Monitored,
        Followed: m.Monitored && !m.HasFile,
        Wanted: m.Monitored && !m.HasFile && m.IsAvailable,
        m.HasFile,
        FileId: m.MovieFile?.Id ?? 0,
        Tags: m.Tags);

    // Un episodio mancante, con la sua serie in Series.
    private static ArrTitle EpisodeTitleOf(SonarrEpisode e, DateTimeOffset now) => new(
        Key(DownloadKinds.Episode, e.Id),
        DownloadKinds.Episode,
        string.Create(CultureInfo.InvariantCulture, $"{e.Series?.Title} · S{e.SeasonNumber:00}E{e.EpisodeNumber:00}"),
        Poster(e.Series?.Images),
        e.Series?.QualityProfileId ?? 0,
        e.Series?.Runtime ?? 0,
        e.AirDateUtc,
        e.Monitored,
        Followed: e.Monitored,
        Wanted: e.Monitored && e.AirDateUtc <= now,
        HasFile: false,
        SeriesId: e.SeriesId,
        EpisodeNumber: e.EpisodeNumber,
        Tags: e.Series?.Tags);

    internal static string SeasonTitleOf(string? series, int season) =>
        string.Create(CultureInfo.InvariantCulture, $"{series} · Stagione {season}");

    // Solo sotto _lock. Spento: niente voci nuove e niente download fermi da togliere (ruling 12).
    private void Apply(
        ArrKind kind,
        ArrView view,
        DateTimeOffset now,
        bool enabled,
        List<(ArrKind, int, string)> stalled,
        List<UpgradeCheck> checks,
        List<ManualImport> imports)
    {
        // 1-2. I titoli da seguire hanno una voce; quelle che ci sono si aggiornano.
        foreach (var title in view.Titles.Values.Where(t => t.Wanted))
        {
            if ((Book.Get(title.Key) ?? (enabled ? Create(title, now) : null)) is { } existing)
            {
                Describe(existing, title);
            }
        }

        // 3. La coda, anche quella che non ha avviato WonderFlix.
        foreach (var (key, item) in view.Queue)
        {
            var entry = Book.Get(key);
            if (entry is null)
            {
                // Un episodio che non manca non è da seguire (ha il file o non è monitorato).
                if (!enabled || !view.Titles.TryGetValue(key, out var title))
                {
                    continue;
                }

                entry = Create(title, now);
            }

            if (Track(entry, item, now, imports) && enabled)
            {
                // Un pack ha un elemento per episodio: si tolgono tutti, prima quello della voce.
                foreach (var queueId in view.SeasonQueue?.GetValueOrDefault(key)?.Select(q => q.Id) ?? [item.Id])
                {
                    stalled.Add((kind, queueId, key));
                }
            }
        }

        // Un torrent nostro che il libro non segue più (o senza qBittorrent) non resta "in download" per sempre: è un download sparito.
        foreach (var entry in Book.Entries.Where(e => ServiceOf(e.Kind) == kind && e.DirectHash is { } hash && (qbit is null || !Book.DirectGrabs.ContainsKey(hash))))
        {
            entry.DirectHash = null;
        }

        // 4-5. Download finiti e titoli da non seguire più. Un torrent nostro non è in coda: lo segue ApplyDirect.
        foreach (var entry in Book.Entries.Where(e => ServiceOf(e.Kind) == kind && !view.Queue.ContainsKey(e.Key) && e.DirectHash is null))
        {
            var title = view.Titles.GetValueOrDefault(entry.Key);

            // "Scarta" ha già rimesso la voce in attesa: qui si sa quali episodi mancano ancora.
            if (entry.PackDiscarded)
            {
                entry.MissedByPack |= PackMissedSome(entry, view);
                entry.PackDiscarded = false;
            }

            // Scaricata da WonderFlix ma non ancora vista in coda.
            var grabbed = entry.QueueId is null && entry.State == DownloadStates.Downloading;
            if (entry.QueueId is not null || grabbed)
            {
                var hasFile = title is null ? view.AbsentHasFile : title.HasFile;
                var upgrade = entry.PreviousScore is not null;
                if (grabbed && entry.LastSearchAt is { } grabbedAt && now - grabbedAt < CycleInterval && (upgrade || !hasFile))
                {
                    // Radarr/Sonarr non l'hanno ancora messa in coda: riscaricarla farebbe due copie.
                    // Per un upgrade il file che c'è può essere ancora quello vecchio.
                }
                else if (hasFile && upgrade && UpgradeCheckOf(entry, title) is { } check)
                {
                    // Il file c'era già: se è cambiato lo dice solo il file (decisione 2 non basta).
                    checks.Add(check);
                }
                else if (hasFile)
                {
                    OnImported(entry, now);
                }
                else if (title?.Followed != true)
                {
                    // Fallito, ma il titolo non è più da seguire (tolto o non monitorato).
                    Book.Remove(entry.Key);
                }
                else
                {
                    // Radarr e Sonarr hanno già messo in blocklist la release fallita (decisione 2).
                    if (PackMissedSome(entry, view))
                    {
                        entry.MissedByPack = true;
                    }

                    BackToWaiting(entry, now);
                }
            }
            else if (entry.State is DownloadStates.Waiting or DownloadStates.NeedsYou && title?.Followed != true)
            {
                Book.Remove(entry.Key);
            }
            else if (entry.State == DownloadStates.UpgradeWatch
                && ((entry.Stopgap is null && now >= entry.UpgradeUntil) || (title is null ? !view.AbsentHasFile : !title.Monitored)))
            {
                // Finestra chiusa (lo riprende "Da ripassare"; un tappabuchi non ha finestra), o titolo tolto o non monitorato.
                // Un episodio col file non è tra i mancanti: si segue fino a UpgradeUntil.
                Book.Remove(entry.Key);
            }
        }
    }

    // I torrent di qBittorrent, solo se ce n'è uno nostro da seguire, con gli hash seguiti prima della lettura; Torrents null senza
    // qBittorrent o se non risponde (le voci restano come sono).
    private async Task<(IReadOnlyList<QbitTorrent>? Torrents, IReadOnlySet<string> Tracked)> ReadDirectTorrentsAsync(CancellationToken cancellationToken)
    {
        IReadOnlySet<string> tracked;
        lock (_lock)
        {
            if (qbit is null || Book.DirectGrabs.Count == 0)
            {
                return (null, new HashSet<string>());
            }

            tracked = Book.DirectGrabs.Keys.ToHashSet();
        }

        try
        {
            return (await qbit.GetTorrentsAsync(cancellationToken).ConfigureAwait(false), tracked);
        }
        catch (QbitException ex)
        {
            logger.LogWarning("Download automatici: qBittorrent non ha risposto ({Error}), i torrent diretti restano come sono", ex.Error);
            return (null, tracked);
        }
    }

    // Solo sotto _lock. I torrent messi da noi in qBittorrent: uno sparito si dimentica e la sua voce torna da cercare come un
    // download sparito; uno finito si importa (ImportDirectAsync). Restituisce i finiti. Sparito solo se era seguito prima
    // della lettura (tracked): uno aggiunto mentre si leggeva i torrent non poteva esserci.
    private List<(string Key, string Hash, QbitTorrent Torrent)> ApplyDirect((IReadOnlyList<QbitTorrent>? Torrents, IReadOnlySet<string> Tracked) read, DateTimeOffset now)
    {
        var finished = new List<(string, string, QbitTorrent)>();
        if (read.Torrents is not { } torrents)
        {
            return finished;
        }

        var byHash = ByKey(torrents.Where(t => !string.IsNullOrEmpty(t.Hash)), t => t.Hash!.ToLowerInvariant());
        foreach (var (hash, key) in Book.DirectGrabs.ToList())
        {
            var entry = Book.Get(key) is { } found && found.DirectHash == hash ? found : null;
            if (!byHash.TryGetValue(hash, out var torrent))
            {
                if (!read.Tracked.Contains(hash))
                {
                    continue;
                }

                Book.DirectGrabs.Remove(hash);
                if (entry is not null)
                {
                    logger.LogInformation("Download automatici: {Key}, il torrent diretto non c'è più in qBittorrent", key);
                    entry.DirectHash = null;
                    BackToWaiting(entry, now);
                }
            }
            else if (entry is not null && torrent is { Progress: >= 1, ContentPath.Length: > 0 })
            {
                finished.Add((key, hash, torrent));
            }
        }

        return finished;
    }

    // Un torrent diretto finito: l'import per cartella, poi la voce resta "in download" come dopo un grab finché il file non c'è.
    // Se Sonarr/Radarr non rispondono si riprova al giro dopo.
    private async Task ImportDirectAsync(string key, string hash, QbitTorrent torrent)
    {
        if (!DownloadKey.TryParse(key, out var parsed))
        {
            return;
        }

        bool stopgap;
        lock (_lock)
        {
            stopgap = Book.Get(key)?.Stopgap == DownloadStopgaps.Quality;
        }

        var (files, error) = await ImportFolderAsync(parsed, torrent, skipWithFile: stopgap).ConfigureAwait(false);
        if (files is null && error != "NoFiles")
        {
            logger.LogWarning("Download automatici: {Key}, import del torrent diretto non riuscito ({Error}): si riprova", key, error);
            return;
        }

        lock (_lock)
        {
            if (Book.Get(key) is { } entry && entry.DirectHash == hash)
            {
                entry.DirectHash = null;
                entry.LastSearchAt = time.GetUtcNow();

                // Senza file del titolo la release si ricorda come un rifiuto del client: la ricerca dopo ne sceglie un'altra.
                // Il torrent non si segue più: resta in qBittorrent e compare fra i download senza titolo.
                if (files is null)
                {
                    if (LatestChoice(key) is { } chosen)
                    {
                        RememberRefused(entry, chosen.Guid, chosen.IndexerId);
                    }

                    Book.DirectGrabs.Remove(hash);
                }
            }
        }

        if (files is null)
        {
            // Nessun file del titolo nel torrent: senza file la voce torna da cercare dopo un giro, come un download sparito.
            logger.LogWarning("Download automatici: {Key}, nel torrent diretto non c'è nessun file del titolo", key);
        }
        else if (files.Count == 0)
        {
            logger.LogInformation("Download automatici: {Key}, il titolo ha già i suoi file: il torrent diretto del tappabuchi non si importa", key);
        }
        else
        {
            logger.LogInformation("Download automatici: {Key} importato dal torrent diretto, {Files} file", key, files.Count);
        }
    }

    // Solo sotto _lock. True se il download è fermo da StalledAfter.
    private bool Track(DownloadEntry entry, ArrQueueItem item, DateTimeOffset now, List<ManualImport> imports)
    {
        // Fermo solo se scarica davvero: in coda, in pausa o col client giù l'orologio riparte (decisione 3).
        var active = IsActive(item);

        // Prima che QueueId cambi: un altro elemento è un altro rifiuto, con il suo orologio.
        entry.ImportWarningSince = !IsImportRejected(item) ? null
            : entry.QueueId == item.Id && entry.ImportWarningSince is { } warned ? warned
            : now;
        if (!active || entry.QueueId != item.Id || entry.LastSizeLeft != item.Sizeleft)
        {
            entry.QueueId = item.Id;
            entry.LastSizeLeft = item.Sizeleft;
            entry.LastProgressAt = now;
        }

        // Il magnet non si risolve: l'orologio parte da quando Radarr/Sonarr hanno preso il download (stabile, e corregge anche
        // un valore salvato più tardi da una versione precedente); se manca o è nel futuro, dalla prima volta che lo vediamo.
        entry.MetadataSince = IsFetchingMetadata(item) ? item.Added is { } added && added <= now ? added : entry.MetadataSince ?? now : null;
        entry.State = DownloadStates.Downloading;
        entry.Reason = null;
        entry.DownloadId = item.DownloadId;
        entry.BlockedMessage = null;
        if (IsImportBlocked(item))
        {
            OnImportBlocked(entry, item, now, imports);
            return false;
        }

        // Radarr/Sonarr non lo bloccano più: l'import dell'admin è andato avanti.
        entry.AdminImportAt = null;

        return (active && entry.LastProgressAt is { } since && now - since >= DownloadSchedule.StalledAfter)
            || (entry.MetadataSince is { } metadata && now - metadata >= DownloadSchedule.MetadataStalledAfter);
    }

    // Un import fallito ("Not a Custom Format upgrade", ma anche "No files found are eligible"): Radarr/Sonarr ritentano,
    // quindi può passare da solo. Per questo serve l'admin solo se dura un giro intero (OnImportBlocked).
    private static bool IsImportRejected(ArrQueueItem item) =>
        string.Equals(item.TrackedDownloadState, ImportPendingState, StringComparison.OrdinalIgnoreCase)
        && string.Equals(item.TrackedDownloadStatus, WarningStatus, StringComparison.OrdinalIgnoreCase);

    internal static bool IsImportBlocked(ArrQueueItem item) =>
        string.Equals(item.TrackedDownloadState, ImportBlockedState, StringComparison.OrdinalIgnoreCase) || IsImportRejected(item);

    // In coda, ma il client sta ancora cercando i metadati del magnet ("qBittorrent is downloading metadata"): per Radarr/Sonarr "downloading" senza scaricare.
    private static bool IsFetchingMetadata(ArrQueueItem item) =>
        string.Equals(item.TrackedDownloadState, DownloadingState, StringComparison.OrdinalIgnoreCase)
        && item.ErrorMessage?.Contains("metadata", StringComparison.OrdinalIgnoreCase) == true;

    // Scarica (anche senza connessioni, "warning"): solo così può essere fermo (ruling 11).
    private static bool IsActive(ArrQueueItem item) =>
        string.Equals(item.TrackedDownloadState, DownloadingState, StringComparison.OrdinalIgnoreCase)
        && (string.Equals(item.Status, DownloadingState, StringComparison.OrdinalIgnoreCase)
            || string.Equals(item.Status, WarningStatus, StringComparison.OrdinalIgnoreCase));

    // Solo sotto _lock. Il file è arrivato: sotto l'obiettivo (o senza) si tengono d'occhio gli upgrade (spec T §5.3).
    private void OnImported(DownloadEntry entry, DateTimeOffset now)
    {
        logger.LogInformation("Download automatici: {Key} importato", entry.Key);
        var service = ServiceOf(entry.Kind);
        var thresholds = settings.For(service, entry.ProfileId, entry.ProfileName);

        // Un tappabuchi resta tale finché il file non rispetta peso e punteggio minimi (spec §5.1).
        if (entry.Stopgap is not null)
        {
            entry.Stopgap = DownloadRule.StopgapKindOf(
                entry.CurrentScore ?? 0, entry.CurrentSizeBytes ?? 0, entry.RuntimeMinutes, service == ArrKind.Radarr, settings.MinGbPerHour, thresholds.MinScore, LatestChoice(entry.Key)?.Resolution ?? 0);
        }

        // CurrentScore c'è solo per una scelta di WonderFlix: gli altri download non hanno upgrade (spec T §11).
        // Un titolo accettato ("va bene così" o "Alleggerisci") non ha upgrade; un tappabuchi sì, anche all'obiettivo.
        if (entry.Stopgap is null && (entry.CurrentScore is not { } score || score >= thresholds.TargetScore || Book.IsAccepted(entry.Key)))
        {
            Book.Remove(entry.Key);
            return;
        }

        var chosenAt = LatestChoice(entry.Key)?.At ?? now;
        entry.State = DownloadStates.UpgradeWatch;
        entry.Reason = null;
        entry.QueueId = null;
        entry.LastSizeLeft = null;
        entry.LastProgressAt = null;
        entry.MetadataSince = null;
        entry.PreviousScore = null;
        entry.PreviousQualityId = null;
        entry.PreviousSizeBytes = null;
        entry.AdminImportAt = null;
        entry.UpgradeUntil = chosenAt + DownloadSchedule.UpgradeWindow;
        entry.NextSearchAt = DownloadSchedule.Next(chosenAt, now);
    }

    // Solo sotto _lock. Radarr/Sonarr non riescono a importare: serve l'admin. Una release scelta dall'admin che non
    // importerebbero si importa a mano, una volta sola: se al giro dopo è ancora bloccata, serve l'admin (decisione 9).
    private static void OnImportBlocked(DownloadEntry entry, ArrQueueItem item, DateTimeOffset now, List<ManualImport> imports)
    {
        if (IsImportRejected(item) && now - entry.ImportWarningSince < CycleInterval)
        {
            return;
        }

        var pending = entry.ManualImportPending && !string.IsNullOrEmpty(item.DownloadId);
        entry.ManualImportPending = false;
        if (pending)
        {
            imports.Add(new ManualImport(entry.Key, ServiceOf(entry.Kind), item.DownloadId!, item.Id));

            // Un giro subito dopo vede ancora la coda vecchia: non è un blocco.
            entry.AdminImportAt = now;
            return;
        }

        // "Importa comunque" appena premuto: la coda può essere ancora quella di prima, per un giro resta in download.
        if (entry.AdminImportAt is { } importedAt && now - importedAt < CycleInterval)
        {
            return;
        }

        entry.AdminImportAt = null;

        entry.State = DownloadStates.NeedsYou;
        entry.Reason = DownloadReasons.ImportBlocked;
        entry.BlockedMessage = StatusMessageOf([item]);
    }

    /// <summary>Il perché di Radarr/Sonarr, così com'è: i primi tre messaggi diversi, uno per riga; null senza messaggi.</summary>
    internal static string? StatusMessageOf(IEnumerable<ArrQueueItem> items)
    {
        var messages = items.SelectMany(i => i.StatusMessages ?? []).SelectMany(m => m?.Messages ?? []).Where(m => !string.IsNullOrWhiteSpace(m)).Distinct().Take(3).ToList();
        return messages.Count > 0 ? string.Join('\n', messages) : null;
    }

    private async Task RemoveStalledAsync(ArrKind kind, int queueId, string key, CancellationToken cancellationToken)
    {
        try
        {
            await arr.RemoveFromQueueAsync(kind, queueId, blocklist: true, removeFromClient: true, cancellationToken).ConfigureAwait(false);
        }
        catch (Exception ex) when (!cancellationToken.IsCancellationRequested)
        {
            // La voce resta com'è: il prossimo giro ci riprova.
            logger.LogWarning("Download automatici: {Key} fermo, {Kind} non l'ha tolto dalla coda ({Error})", key, kind, ErrorOf(ex));
            return;
        }

        string? title = null;
        var after = DownloadSchedule.StalledAfter;
        lock (_lock)
        {
            if (Book.Get(key) is { } entry && entry.QueueId == queueId)
            {
                title = entry.Title;

                // Fermo sui metadati: la soglia è un'altra (BackToWaiting e BackToUpgradeWatch azzerano MetadataSince).
                if (entry.MetadataSince is not null)
                {
                    after = DownloadSchedule.MetadataStalledAfter;
                }

                // Un upgrade fermo torna a UpgradeWatch con il file di prima, un primo download in attesa.
                if (entry.PreviousScore is not null)
                {
                    BackToUpgradeWatch(entry, time.GetUtcNow());
                }
                else
                {
                    BackToWaiting(entry, time.GetUtcNow());
                }
            }
        }

        logger.LogInformation("Download automatici: {Key} fermo da {Hours} ore, tolto dalla coda", key, after.TotalHours);

        // Una voce di storico per ogni rimozione: la chiave con l'ora la rende unica.
        if (alerts is not null && title is not null)
        {
            await alerts.RaiseAsync(new AdminAlert($"stalled:{key}:{time.GetUtcNow().Ticks}", InboxEntryTypes.DownloadStalled, title)).ConfigureAwait(false);
        }
    }

    private DownloadEntry Create(ArrTitle title, DateTimeOffset now)
    {
        var entry = new DownloadEntry
        {
            Key = title.Key,
            Kind = title.Kind,
            State = DownloadStates.Waiting,
            AvailableSince = title.AvailableSince ?? now,
            NextSearchAt = now,
        };
        Describe(entry, title);
        Book.Put(entry);
        return entry;
    }

    // Titolo, poster, profilo e durata possono cambiare in Radarr/Sonarr.
    private static void Describe(DownloadEntry entry, ArrTitle title)
    {
        entry.Title = title.Title;
        entry.PosterUrl = title.PosterUrl;
        entry.ProfileId = title.ProfileId;
        entry.RuntimeMinutes = title.RuntimeMinutes;
        entry.SeriesId = title.SeriesId;
    }

    private static void BackToWaiting(DownloadEntry entry, DateTimeOffset now)
    {
        entry.State = DownloadStates.Waiting;
        entry.Reason = null;
        entry.QueueId = null;
        entry.LastSizeLeft = null;
        entry.LastProgressAt = null;
        entry.MetadataSince = null;
        entry.NextSearchAt = now;

        // Il file non è arrivato: la scelta non conta più per gli upgrade.
        entry.CurrentScore = null;
        entry.CurrentQualityId = null;
        entry.CurrentSizeBytes = null;
        entry.PreviousScore = null;
        entry.PreviousQualityId = null;
        entry.PreviousSizeBytes = null;
    }

    private static string Key(string kind, int id) => new DownloadKey(kind, id, 0).ToString();

    private static ArrKind ServiceOf(string kind) => ReleaseFinder.ServiceOf(kind);

    // Solo il codice, mai il messaggio: può contenere indirizzi o query.
    private static string ErrorOf(Exception ex) => ex is ArrException arrError ? arrError.Error.ToString() : ex.GetType().Name;

    internal static string? Poster(List<ArrImage?>? images) =>
        images?.FirstOrDefault(i => string.Equals(i?.CoverType, "poster", StringComparison.OrdinalIgnoreCase))?.RemoteUrl;

    // Il primo per chiave: un doppione nella risposta non deve far saltare il giro.
    private static Dictionary<TKey, T> ByKey<TKey, T>(IEnumerable<T> items, Func<T, TKey> key)
        where TKey : notnull
    {
        var result = new Dictionary<TKey, T>();
        foreach (var item in items)
        {
            result.TryAdd(key(item), item);
        }

        return result;
    }
}
