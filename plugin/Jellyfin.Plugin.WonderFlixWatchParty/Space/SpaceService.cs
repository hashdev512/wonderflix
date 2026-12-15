using System.Globalization;
using System.Threading.Channels;
using Jellyfin.Plugin.WonderFlixWatchParty.Downloads;
using Jellyfin.Plugin.WonderFlixWatchParty.Home;
using Jellyfin.Plugin.WonderFlixWatchParty.Hub;
using Jellyfin.Plugin.WonderFlixWatchParty.Protocol;
using Jellyfin.Plugin.WonderFlixWatchParty.Seerr;
using Microsoft.Extensions.Logging;

namespace Jellyfin.Plugin.WonderFlixWatchParty.Space;

/// <summary>
/// Lo spazio sul seedbox (spec U §6 e §7.3): il calcolo e la panoramica (SpaceService.Scan.cs), tenuti, torrent in
/// attesa di fine seed e le operazioni, una alla volta da una coda (SpaceService.Operations.cs). Stato in <see cref="SpaceBook"/>, su disco con
/// <see cref="SpaceStore"/>. Sicuro tra thread: il libro sta sotto un lock che non resta mai preso durante un'attesa.
/// </summary>
public sealed partial class SpaceService(
    IArrClient arr,
    ISeerrClient seerr,
    ISeerrSettings seerrSettings,
    IQbitClient qbit,
    IFileProbe probe,
    ILibraryRefresh library,
    ISpaceSettings settings,
    SpaceStore store,
    IViewingFacts viewing,
    ISeriesIndex jellyfin,
    RatingService ratings,
    IUserDirectory users,
    DownloadService downloads,
    TimeProvider time,
    ILogger<SpaceService> logger,
    AdminAlerts? alerts = null)
{
    /// <summary>Ogni quanto si controllano i torrent in attesa di fine seed (spec U §6.3).</summary>
    public static readonly TimeSpan PendingInterval = TimeSpan.FromHours(1);

    /// <summary>La chiave di "togli tutti quelli possibili ora" (decisione 11).</summary>
    public const string AllTorrentsKey = "all-torrents";

    /// <summary>Il titolo dell'operazione "togli tutti", mostrato nell'app.</summary>
    private const string AllTorrentsTitle = "Pulizia: torrent senza libreria";

    private const string TorrentPrefix = "torrent:";

    /// <summary>La chiave dell'avviso del disco quasi pieno: nessun'altra chiave comincia così.</summary>
    public const string QuotaAlertKey = "quota";

    private readonly Lock _lock = new();
    private readonly Channel<string> _queue = Channel.CreateUnbounded<string>(new UnboundedChannelOptions { SingleReader = true });

    // Il calcolo su cui è partita ogni operazione in coda; solo sotto _lock.
    private readonly Dictionary<string, SpaceScan> _scanOf = [];
    private SpaceBook? _book;

    /// <summary>L'esito di <see cref="Start"/>.</summary>
    public enum StartOutcome
    {
        Started,

        /// <summary>Tipo sconosciuto o chiave nel formato sbagliato.</summary>
        Invalid,

        /// <summary>La chiave non è nell'ultimo calcolo.</summary>
        Unknown,

        /// <summary>Un'operazione sulla stessa chiave è in coda o in corso.</summary>
        Busy,

        /// <summary>Non c'è ancora un calcolo.</summary>
        NotReady,
    }

    /// <summary>L'ultimo calcolo; null fino al primo.</summary>
    internal SpaceScan? LastScan { get; set; }

    // Solo sotto _lock. Il file si legge alla prima occasione.
    private SpaceBook Book
    {
        get
        {
            if (_book is null)
            {
                _book = store.Load();

                // Un'operazione in coda o in corso quando il server si è fermato non riparte: risulta fallita e si può ripremere.
                var stuck = _book.Operations.Where(IsActive).ToList();
                foreach (var operation in stuck)
                {
                    Abort(operation);
                }

                // Salvato subito: a un altro riavvio l'operazione non fallisce (e non avvisa) di nuovo.
                if (stuck.Count > 0)
                {
                    Save();
                }
            }

            return _book;
        }
    }

    /// <summary>
    /// Mette in coda un'operazione (spec U §6.2): controlla tipo e chiave, cerca la chiave nell'ultimo
    /// calcolo, la crea con tutti i passi in attesa e la salva. L'id serve per seguirla.
    /// </summary>
    public (StartOutcome Outcome, string? Id) Start(string kind, string key)
    {
        if (!IsValidKey(kind, key))
        {
            return (StartOutcome.Invalid, null);
        }

        if (LastScan is not { } scan)
        {
            return (StartOutcome.NotReady, null);
        }

        if (TitleOf(scan, kind, key) is not { } title)
        {
            return (StartOutcome.Unknown, null);
        }

        var operation = new SpaceOperation
        {
            Id = Guid.NewGuid().ToString("N"),
            Kind = kind,
            Key = key,
            Title = title,
            State = SpaceOperationStates.Queued,
            StartedAt = time.GetUtcNow(),
            Steps = [.. StepsOf(kind).Select(name => new SpaceStep { Name = name, State = SpaceStepStates.Waiting })],
        };
        lock (_lock)
        {
            // Un titolo tenuto (o la serie di una stagione tenuta, o una serie con una stagione tenuta) non è più nelle liste (spec U §4.2).
            if (Book.IsKept(key)
                || (kind == SpaceKinds.Season && Book.IsKept("series:" + key.Split(':')[1]))
                || (kind == SpaceKinds.Series && Book.Kept.Any(k => k.Key.StartsWith("season:" + key.Split(':')[1] + ":", StringComparison.Ordinal))))
            {
                return (StartOutcome.Unknown, null);
            }

            if (Book.Operations.Any(o => o.Key == key && IsActive(o)))
            {
                return (StartOutcome.Busy, null);
            }

            Book.AddOperation(operation);
            _scanOf[operation.Id] = scan;
            Save();
        }

        _queue.Writer.TryWrite(operation.Id);
        logger.LogInformation("Spazio: operazione {Kind} su {Key} in coda", kind, LogKey(key));
        return (StartOutcome.Started, operation.Id);
    }

    /// <summary>L'operazione con quell'id; null se non c'è.</summary>
    public SpaceOperationDto? Operation(string id)
    {
        lock (_lock)
        {
            return Book.Operation(id)?.ToDto();
        }
    }

    /// <summary>Legge subito space.json (all'avvio del plugin): un'operazione rimasta a metà risulta fallita, i problemi finiscono nel registro.</summary>
    public void Load()
    {
        lock (_lock)
        {
            _ = Book;
        }
    }

    /// <summary>"Tienilo" (spec U §6.4).</summary>
    public void Keep(string key, string title)
    {
        lock (_lock)
        {
            Book.Keep(key, title);
            Save();
        }
    }

    public void Unkeep(string key)
    {
        lock (_lock)
        {
            Book.Unkeep(key);
            Save();
        }
    }

    /// <summary>"Già al minimo": segna la riga di Alleggerire con il peso dell'ultimo calcolo; falso se lì non c'è.</summary>
    public bool MarkAtMinimum(string key, string title)
    {
        if (LastScan?.Lighten.FirstOrDefault(r => r.Dto.Key == key) is not { } row)
        {
            return false;
        }

        lock (_lock)
        {
            Book.MarkAtMinimum(key, title, row.Dto.SizeBytes);
            Save();
        }

        return true;
    }

    public void UnmarkAtMinimum(string key)
    {
        lock (_lock)
        {
            Book.UnmarkAtMinimum(key);
            Save();
        }
    }

    /// <summary>Toglie un torrent dall'attesa e lo lascia in qBittorrent (spec U §6.3); falso se non c'era.</summary>
    public bool DropPending(string hash)
    {
        lock (_lock)
        {
            if (!Book.RemovePending(hash))
            {
                return false;
            }

            Save();
            return true;
        }
    }

    /// <summary>Legge il libro sotto il lock: per la panoramica e per i test. Chi lo usa fuori dai test copia quello che gli serve.</summary>
    internal T Read<T>(Func<SpaceBook, T> read)
    {
        lock (_lock)
        {
            return read(Book);
        }
    }

    /// <summary>
    /// Il controllo orario dei torrent in attesa (spec U §6.3): quelli spariti da qBittorrent escono, quelli che la
    /// regola del seed ora permette si tolgono con i file e restano come operazione automatica. Se qBittorrent non
    /// risponde si riprova al giro dopo. Chi condivide un percorso con un torrent che resta va via senza file.
    /// </summary>
    public async Task CheckPendingAsync(CancellationToken cancellationToken)
    {
        List<PendingTorrent> pending;
        lock (_lock)
        {
            pending = [.. Book.Pending];
        }

        if (pending.Count == 0)
        {
            return;
        }

        try
        {
            var live = (await qbit.GetTorrentsAsync(cancellationToken).ConfigureAwait(false))
                .Where(t => t.Hash is not null)
                .DistinctBy(t => t.Hash)
                .ToDictionary(t => t.Hash!);
            foreach (var torrent in pending)
            {
                if (!live.TryGetValue(torrent.Hash, out var now))
                {
                    lock (_lock)
                    {
                        Book.RemovePending(torrent.Hash);
                        Save();
                    }

                    logger.LogInformation("Spazio: il torrent in attesa {Hash} non è più in qBittorrent", Short(torrent.Hash));
                    continue;
                }

                // Il tracker dal vivo; se qBittorrent non ne ha uno attivo, quello salvato.
                var host = SeedRule.HostOf(now.Tracker) is { Length: > 0 } h ? h : torrent.Tracker;
                var facts = new TorrentFacts(torrent.Hash, torrent.Name, host, now.Size, now.Progress, now.Ratio, SeedRule.EffectiveSeedingSeconds(now, time.GetUtcNow()));
                if (SeedRule.Check(facts, settings.Seed, time.GetUtcNow()).CanRemoveNow)
                {
                    await RemovePendingAsync(torrent, cancellationToken).ConfigureAwait(false);
                }
            }
        }
        catch (QbitException ex)
        {
            logger.LogWarning("Spazio: qBittorrent non risponde ({Error}), i torrent in attesa si ricontrollano al prossimo giro", ex.Error);
        }
        catch (TimeoutException)
        {
            logger.LogWarning("Spazio: stat non risponde, i torrent in attesa si ricontrollano al prossimo giro");
        }
    }

    private async Task RemovePendingAsync(PendingTorrent torrent, CancellationToken cancellationToken)
    {
        lock (_lock)
        {
            // Tolto dall'attesa mentre si leggeva qBittorrent (DropPending): resta in qBittorrent.
            if (!Book.Pending.Any(p => p.Hash == torrent.Hash))
            {
                return;
            }
        }

        // Dal vivo: in 30 giorni un altro torrent può essere arrivato sullo stesso percorso, e i dati restano a lui.
        var live = await ReadTorrentsAsync(cancellationToken).ConfigureAwait(false);
        var before = ReadQuota();
        var withFiles = await DeleteTorrentsAsync([torrent.Hash], live, cancellationToken).ConfigureAwait(false);
        var now = time.GetUtcNow();
        var after = ReadQuota();
        var afterBytes = QuotaAfter(after, now);
        lock (_lock)
        {
            Book.RemovePending(torrent.Hash);
            Book.AddOperation(new SpaceOperation
            {
                Id = Guid.NewGuid().ToString("N"),
                Kind = SpaceKinds.Torrent,
                Key = TorrentPrefix + torrent.Hash,
                Title = torrent.Title,
                State = SpaceOperationStates.Done,
                Auto = true,
                StartedAt = now,
                EndedAt = now,
                EstimatedFreedBytes = withFiles.Count > 0 ? torrent.SizeBytes : 0,
                QuotaBeforeBytes = before?.UsedBytes,
                QuotaAfterBytes = afterBytes,
                Steps =
                [
                    new SpaceStep { Name = SpaceSteps.RemoveTorrents, State = SpaceStepStates.Done, Done = 1, Waiting = 0 },
                    QuotaStep(after),
                ],
            });
            Save();
        }

        logger.LogInformation("Spazio: torrent {Hash} tolto a fine seed obbligatorio", Short(torrent.Hash));
    }

    /// <summary>
    /// I fatti di un torrent dal vivo (decisione 10): il tracker è il campo <c>tracker</c>; solo se è vuoto si leggono
    /// i tracker del torrent, e se uno è protetto conta quello.
    /// </summary>
    internal async Task<TorrentFacts> FactsAsync(QbitTorrent torrent, CancellationToken cancellationToken)
    {
        var hash = torrent.Hash ?? "";
        var host = SeedRule.HostOf(torrent.Tracker);
        if (host.Length == 0)
        {
            var hosts = (await qbit.GetTrackersAsync(hash, cancellationToken).ConfigureAwait(false))
                .Select(t => SeedRule.HostOf(t.Url))
                .Where(h => h.Length > 0)
                .ToList();
            host = hosts.FirstOrDefault(h => SeedRule.IsProtected(h, settings.Seed.ProtectedDomains)) ?? hosts.FirstOrDefault() ?? "";
        }

        return new TorrentFacts(hash, torrent.Name ?? "", host, torrent.Size, torrent.Progress, torrent.Ratio, SeedRule.EffectiveSeedingSeconds(torrent, time.GetUtcNow()));
    }

    /// <summary>La quota dal file del cron; null se non è configurato o non si legge.</summary>
    private Quota? ReadQuota() =>
        string.IsNullOrWhiteSpace(settings.QuotaFile) ? null : QuotaFile.Parse(probe.ReadText(settings.QuotaFile));

    /// <summary>
    /// L'avviso del disco quasi pieno (spec V): la quota usata in percentuale (per difetto), da
    /// <see cref="ISpaceSettings.QuotaAlertPercent"/> in su; vuoto sotto la soglia o senza quota configurata.
    /// Null se il file c'è nelle impostazioni ma non si legge: l'avviso resta com'è, perché toglierlo vorrebbe
    /// dire notificarlo di nuovo alla prossima lettura buona.
    /// </summary>
    public IReadOnlyList<AdminAlert>? QuotaAlerts()
    {
        if (string.IsNullOrWhiteSpace(settings.QuotaFile))
        {
            return [];
        }

        if (ReadQuota() is not { } quota)
        {
            return null;
        }

        var percent = (int)(quota.UsedBytes * 100 / quota.LimitBytes);
        return percent >= settings.QuotaAlertPercent
            ? [new AdminAlert(QuotaAlertKey, InboxEntryTypes.DiskAlmostFull, "Spazio", Percent: percent)]
            : [];
    }

    /// <summary>
    /// I byte usati dopo un'operazione partita a <paramref name="startedAt"/>; null se il file della quota non è stato
    /// riscritto da allora (il cron lo aggiorna ogni 10 minuti): l'app mostra la stima.
    /// </summary>
    private long? QuotaAfter(Quota? quota, DateTimeOffset startedAt) =>
        quota is not null && probe.LastWriteTime(settings.QuotaFile) is { } written && written >= startedAt ? quota.UsedBytes : null;

    private SpaceStep QuotaStep(Quota? quota) => quota is not null
        ? new SpaceStep { Name = SpaceSteps.ReadQuota, State = SpaceStepStates.Done }
        : new SpaceStep
        {
            Name = SpaceSteps.ReadQuota,
            State = SpaceStepStates.Skipped,
            Detail = string.IsNullOrWhiteSpace(settings.QuotaFile) ? SpaceDetails.NotConfigured : SpaceDetails.Unreachable,
        };

    // Solo sotto _lock. Un disco che non scrive non deve fermare un'operazione a metà: lo stato resta in memoria.
    private void Save()
    {
        Book.Prune(time.GetUtcNow());
        try
        {
            store.Save(Book);
        }
        catch (Exception ex) when (ex is IOException or UnauthorizedAccessException)
        {
            logger.LogWarning("Spazio: non riesco a salvare il file ({Error})", ex.GetType().Name);
        }
    }

    private static bool IsActive(SpaceOperation operation) =>
        operation.State is SpaceOperationStates.Queued or SpaceOperationStates.Running;

    // Fallita: il passo in corso fallisce, quelli in attesa restano non fatti.
    private void Abort(SpaceOperation operation)
    {
        foreach (var step in operation.Steps)
        {
            if (step.State == SpaceStepStates.Running)
            {
                step.State = SpaceStepStates.Failed;
                step.Detail = SpaceDetails.Failed;
            }
            else if (step.State == SpaceStepStates.Waiting)
            {
                step.State = SpaceStepStates.NotDone;
            }
        }

        operation.State = SpaceOperationStates.Failed;
        operation.EndedAt = time.GetUtcNow();

        // Abort gira sotto _lock: l'avviso parte fuori, e non lancia.
        if (alerts is { } admin)
        {
            var alert = new AdminAlert("space-op:" + operation.Id, InboxEntryTypes.SpaceOperationFailed, operation.Title);
            _ = Task.Run(() => admin.RaiseAsync(alert));
        }
    }

    /// <summary>Il formato della chiave per il tipo (decisione 11).</summary>
    internal static bool IsValidKey(string kind, string key)
    {
        var parts = key.Split(':');
        return kind switch
        {
            SpaceKinds.Movie => parts is ["movie", var id] && IsId(id),
            SpaceKinds.Series => parts is ["series", var id] && IsId(id),
            SpaceKinds.Season => parts is ["season", var id, var season] && IsId(id)
                && int.TryParse(season, NumberStyles.None, CultureInfo.InvariantCulture, out _),
            SpaceKinds.Torrent => parts is ["torrent", { Length: > 0 } hash] && hash.All(char.IsAsciiLetterOrDigit),
            SpaceKinds.AllTorrents => key == AllTorrentsKey,
            SpaceKinds.Orphan or SpaceKinds.Duplicate => parts is ["file", { Length: 16 } h] && h.All(char.IsAsciiHexDigitLower),
            _ => false,
        };
    }

    private static bool IsId(string text) =>
        int.TryParse(text, NumberStyles.None, CultureInfo.InvariantCulture, out var id) && id > 0;

    /// <summary>Il titolo dell'operazione dal calcolo; null se la chiave non c'è (o un file è dell'altro tipo).</summary>
    private static string? TitleOf(SpaceScan scan, string kind, string key) => kind switch
    {
        SpaceKinds.Movie or SpaceKinds.Series or SpaceKinds.Season => scan.Titles.GetValueOrDefault(key)?.Title,
        SpaceKinds.Torrent => scan.Torrents.GetValueOrDefault(key[TorrentPrefix.Length..])?.Name,
        SpaceKinds.AllTorrents => AllTorrentsTitle,
        _ => scan.Files.TryGetValue(key, out var file) && file.Kind == kind ? file.Path[(file.Path.LastIndexOf('/') + 1)..] : null,
    };

    /// <summary>La chiave per il registro: di un torrent solo i primi 8 caratteri dell'hash.</summary>
    private static string LogKey(string key) =>
        key.StartsWith(TorrentPrefix, StringComparison.Ordinal) ? TorrentPrefix + Short(key[TorrentPrefix.Length..]) : key;

    private static string Short(string hash) => hash[..Math.Min(8, hash.Length)];
}
