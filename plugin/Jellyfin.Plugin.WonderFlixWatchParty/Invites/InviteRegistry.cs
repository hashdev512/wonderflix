using Microsoft.Extensions.Logging;

namespace Jellyfin.Plugin.WonderFlixWatchParty.Invites;

/// <summary>Esito di creazione o aggiornamento di un invito nel registro.</summary>
public enum InviteRegistryStatus
{
    Ok,
    NotFound,
    CodeTaken,
    Invalid,
}

/// <summary>Motivo per cui la prenotazione di un riscatto d'invito è rifiutata.</summary>
public enum InviteReserveFailure
{
    NotFound,
    Revoked,
    Expired,
    Exhausted,
    UsernamePending,
}

/// <summary>Prenotazione in volo di un riscatto, emessa da <see cref="InviteRegistry.TryReserveRedemption"/>.</summary>
public sealed record RedemptionReservation(
    Guid InviteId,
    string Username,
    string? InviteLabel,
    int? UserDurationMinutes,
    Guid? EffectiveTemplateUserId);

/// <summary>
/// Registro thread-safe degli inviti e delle scadenze utente, salvato su disco con
/// <see cref="InviteStore"/>. Fuori dal registro girano solo copie difensive.
/// </summary>
public sealed class InviteRegistry(InviteStore store, ILogger<InviteRegistry> logger)
{
    private readonly Lock _lock = new();
    private readonly Dictionary<Guid, int> _inFlightUses = [];
    private readonly HashSet<string> _pendingUsernames = new(StringComparer.OrdinalIgnoreCase);
    private readonly HashSet<RedemptionReservation> _activeReservations = new(ReferenceEqualityComparer.Instance);

    private Dictionary<Guid, InviteRecord>? _invites;
    private Dictionary<string, Guid>? _idsByCode;
    private Dictionary<Guid, UserExpiryRecord>? _users;

    /// <summary>Legge subito il file (all'avvio): eventuali problemi finiscono nel log.</summary>
    public void Load()
    {
        lock (_lock)
        {
            EnsureLoaded();
        }
    }

    /// <summary>Tutti gli inviti ordinati per data di creazione decrescente, come copie.</summary>
    public IReadOnlyList<InviteRecord> GetInvites()
    {
        lock (_lock)
        {
            EnsureLoaded();
            return [.. _invites!.Values
                .OrderByDescending(i => i.CreatedAt)
                .ThenBy(i => i.Id)
                .Select(i => i.Copy())];
        }
    }

    /// <summary>Un invito per id immutabile, come copia; null se assente.</summary>
    public InviteRecord? GetInviteById(Guid id)
    {
        lock (_lock)
        {
            EnsureLoaded();
            return _invites!.TryGetValue(id, out var invite) ? invite.Copy() : null;
        }
    }

    /// <summary>Un invito per codice (case-insensitive), come copia; null se assente o invalido.</summary>
    public InviteRecord? GetInviteByCode(string code)
    {
        if (InviteRules.CleanSlug(code) is not { } cleanedCode)
        {
            return null;
        }

        lock (_lock)
        {
            EnsureLoaded();
            return _idsByCode!.TryGetValue(cleanedCode, out var id) && _invites!.TryGetValue(id, out var invite)
                ? invite.Copy()
                : null;
        }
    }

    /// <summary>Numero di riscatti attualmente prenotati in memoria per l'invito indicato.</summary>
    public int GetInFlightUses(Guid inviteId)
    {
        lock (_lock)
        {
            return _inFlightUses.GetValueOrDefault(inviteId);
        }
    }

    /// <summary>Crea un nuovo invito verificando formato e univocità case-insensitive del codice.</summary>
    public InviteRegistryStatus CreateInvite(InviteRecord record)
    {
        ArgumentNullException.ThrowIfNull(record);

        if (InviteRules.CleanSlug(record.Code) is not { } cleanedCode
            || !InviteRules.TryCleanLabel(record.Label, out var cleanedLabel)
            || !InviteRules.IsValidMaxUses(record.MaxUses)
            || !InviteRules.IsValidDurationMinutes(record.UserDurationMinutes)
            || record.TemplateUserId == Guid.Empty
            || record.Uses < 0)
        {
            return InviteRegistryStatus.Invalid;
        }

        lock (_lock)
        {
            EnsureLoaded();

            var id = record.Id == Guid.Empty ? Guid.NewGuid() : record.Id;
            if (_invites!.ContainsKey(id))
            {
                return InviteRegistryStatus.Invalid;
            }

            if (_idsByCode!.ContainsKey(cleanedCode))
            {
                return InviteRegistryStatus.CodeTaken;
            }

            var copy = record.Copy();
            copy.Id = id;
            copy.Code = cleanedCode;
            copy.Label = cleanedLabel;

            _invites[id] = copy;
            _idsByCode[cleanedCode] = id;
            Persist();
            return InviteRegistryStatus.Ok;
        }
    }

    /// <summary>
    /// Aggiorna i campi modificabili di un invito preservando <c>Uses</c>, <c>RedeemedBy</c>,
    /// <c>CreatedAt</c> e i riscatti in volo. Rifiuta codici già usati da un altro invito.
    /// </summary>
    public InviteRegistryStatus UpdateInvite(
        Guid inviteId,
        string code,
        string? label,
        DateTimeOffset? expiresAt,
        int? maxUses,
        int? userDurationMinutes,
        Guid? templateUserId,
        bool revoked)
    {
        if (InviteRules.CleanSlug(code) is not { } cleanedCode
            || !InviteRules.TryCleanLabel(label, out var cleanedLabel)
            || !InviteRules.IsValidMaxUses(maxUses)
            || !InviteRules.IsValidDurationMinutes(userDurationMinutes)
            || templateUserId == Guid.Empty)
        {
            return InviteRegistryStatus.Invalid;
        }

        lock (_lock)
        {
            EnsureLoaded();

            if (!_invites!.TryGetValue(inviteId, out var invite))
            {
                return InviteRegistryStatus.NotFound;
            }

            if (_idsByCode!.TryGetValue(cleanedCode, out var existingId) && existingId != inviteId)
            {
                return InviteRegistryStatus.CodeTaken;
            }

            _idsByCode.Remove(invite.Code);
            _idsByCode[cleanedCode] = inviteId;

            invite.Code = cleanedCode;
            invite.Label = cleanedLabel;
            invite.ExpiresAt = expiresAt;
            invite.MaxUses = maxUses;
            invite.UserDurationMinutes = userDurationMinutes;
            invite.TemplateUserId = templateUserId;
            invite.Revoked = revoked;

            Persist();
            return InviteRegistryStatus.Ok;
        }
    }

    /// <summary>Elimina un invito; eventuali riscatti già prenotati restano gestiti in sicurezza al commit o rilascio.</summary>
    public bool DeleteInvite(Guid inviteId)
    {
        lock (_lock)
        {
            EnsureLoaded();

            if (!_invites!.Remove(inviteId, out var removed))
            {
                return false;
            }

            _idsByCode!.Remove(removed.Code);
            Persist();
            return true;
        }
    }

    /// <summary>
    /// Prima fase del riscatto: controlla stato (Revoked → Expired → Exhausted) prima di
    /// <see cref="InviteReserveFailure.UsernamePending"/>, poi riserva uno slot in volo e il nome utente.
    /// </summary>
    public bool TryReserveRedemption(
        string code,
        string username,
        Guid? defaultTemplateUserId,
        DateTimeOffset now,
        out RedemptionReservation? reservation,
        out InviteReserveFailure? failure)
    {
        ArgumentException.ThrowIfNullOrWhiteSpace(username);

        var cleanedCode = InviteRules.CleanSlug(code);
        var normalizedUsername = username.Trim();

        lock (_lock)
        {
            EnsureLoaded();

            if (cleanedCode is null
                || !_idsByCode!.TryGetValue(cleanedCode, out var inviteId)
                || !_invites!.TryGetValue(inviteId, out var invite))
            {
                reservation = null;
                failure = InviteReserveFailure.NotFound;
                return false;
            }

            var status = InviteRules.ComputeStatus(invite, _inFlightUses.GetValueOrDefault(invite.Id), now);
            if (status == InviteRules.StatusRevoked)
            {
                reservation = null;
                failure = InviteReserveFailure.Revoked;
                return false;
            }

            if (status == InviteRules.StatusExpired)
            {
                reservation = null;
                failure = InviteReserveFailure.Expired;
                return false;
            }

            if (status == InviteRules.StatusExhausted)
            {
                reservation = null;
                failure = InviteReserveFailure.Exhausted;
                return false;
            }

            if (_pendingUsernames.Contains(normalizedUsername))
            {
                reservation = null;
                failure = InviteReserveFailure.UsernamePending;
                return false;
            }

            _inFlightUses[invite.Id] = _inFlightUses.GetValueOrDefault(invite.Id) + 1;
            _pendingUsernames.Add(normalizedUsername);

            reservation = new RedemptionReservation(
                invite.Id,
                normalizedUsername,
                invite.Label,
                invite.UserDurationMinutes,
                invite.TemplateUserId ?? defaultTemplateUserId);
            _activeReservations.Add(reservation);
            failure = null;
            return true;
        }
    }

    /// <summary>
    /// Seconda fase del riscatto: libera sempre la prenotazione, aggiorna l'invito se ancora presente
    /// e registra la scadenza utente se prevista (anche qualora l'invito sia stato eliminato nel frattempo).
    /// Idempotente: chiamate ripetute o su prenotazioni già rilasciate restituiscono false.
    /// </summary>
    public bool CommitRedemption(
        RedemptionReservation reservation,
        Guid userId,
        string actualUsername,
        string? language,
        DateTimeOffset now)
    {
        ArgumentNullException.ThrowIfNull(reservation);
        if (userId == Guid.Empty)
        {
            throw new ArgumentException("Id utente non valido.", nameof(userId));
        }

        lock (_lock)
        {
            EnsureLoaded();

            if (!FinalizeReservationUnsafe(reservation))
            {
                return false;
            }

            var changed = false;
            if (_invites!.TryGetValue(reservation.InviteId, out var invite))
            {
                invite.Uses++;
                invite.RedeemedBy.Add(new InviteRedemption
                {
                    UserId = userId,
                    Username = actualUsername,
                    RedeemedAt = now,
                });
                changed = true;
            }

            if (reservation.UserDurationMinutes is { } minutes)
            {
                _users![userId] = new UserExpiryRecord
                {
                    UserId = userId,
                    ExpiresAt = now.AddMinutes(minutes),
                    InviteLabel = reservation.InviteLabel,
                    Language = language,
                    WarningSentAt = null,
                    AdminWarningSentAt = null,
                    DisabledAt = null,
                };
                changed = true;
            }

            if (changed)
            {
                Persist();
            }

            return true;
        }
    }

    /// <summary>
    /// Annulla una prenotazione attiva. Idempotente: chiamate duplicate o successive al commit
    /// restituiscono false senza alterare altre prenotazioni.
    /// </summary>
    public bool ReleaseReservation(RedemptionReservation reservation)
    {
        ArgumentNullException.ThrowIfNull(reservation);

        lock (_lock)
        {
            return FinalizeReservationUnsafe(reservation);
        }
    }

    /// <summary>Scadenza di un utente, come copia; null se l'utente non ha scadenza.</summary>
    public UserExpiryRecord? GetUserExpiry(Guid userId)
    {
        lock (_lock)
        {
            EnsureLoaded();
            return _users!.TryGetValue(userId, out var record) ? record.Copy() : null;
        }
    }

    /// <summary>Tutte le scadenze utente registrate, come copie.</summary>
    public IReadOnlyDictionary<Guid, UserExpiryRecord> GetAllUserExpiries()
    {
        lock (_lock)
        {
            EnsureLoaded();
            return _users!.ToDictionary(pair => pair.Key, pair => pair.Value.Copy());
        }
    }

    /// <summary>
    /// Imposta o aggiorna la scadenza di un utente. Se esiste già, preserva <c>InviteLabel</c> e
    /// <c>Language</c> quando omessi, azzera entrambi i flag di avviso e rimuove <c>DisabledAt</c>
    /// solo se <paramref name="clearDisabledAt"/> è true.
    /// </summary>
    public void SetUserExpiry(
        Guid userId,
        DateTimeOffset expiresAt,
        bool clearDisabledAt,
        string? inviteLabel = null,
        string? language = null)
    {
        if (userId == Guid.Empty)
        {
            throw new ArgumentException("Id utente non valido.", nameof(userId));
        }

        lock (_lock)
        {
            EnsureLoaded();

            if (_users!.TryGetValue(userId, out var record))
            {
                record.ExpiresAt = expiresAt;
                record.WarningSentAt = null;
                record.AdminWarningSentAt = null;
                if (clearDisabledAt)
                {
                    record.DisabledAt = null;
                }

                if (inviteLabel is not null)
                {
                    record.InviteLabel = inviteLabel;
                }

                if (language is not null)
                {
                    record.Language = language;
                }
            }
            else
            {
                _users[userId] = new UserExpiryRecord
                {
                    UserId = userId,
                    ExpiresAt = expiresAt,
                    InviteLabel = inviteLabel,
                    Language = language,
                    WarningSentAt = null,
                    AdminWarningSentAt = null,
                    DisabledAt = null,
                };
            }

            Persist();
        }
    }

    /// <summary>Rimuove la scadenza di un utente; true se esisteva.</summary>
    public bool RemoveUserExpiry(Guid userId)
    {
        lock (_lock)
        {
            EnsureLoaded();
            if (!_users!.Remove(userId))
            {
                return false;
            }

            Persist();
            return true;
        }
    }

    /// <summary>Segna inviato l'avviso utente solo se <c>ExpiresAt</c> coincide ancora.</summary>
    public bool MarkWarningSent(Guid userId, DateTimeOffset expectedExpiresAt, DateTimeOffset sentAt) =>
        UpdateExpiryIfUnchanged(userId, expectedExpiresAt, record => record.WarningSentAt = sentAt);

    /// <summary>Segna inviato l'avviso admin solo se <c>ExpiresAt</c> coincide ancora.</summary>
    public bool MarkAdminWarningSent(Guid userId, DateTimeOffset expectedExpiresAt, DateTimeOffset sentAt) =>
        UpdateExpiryIfUnchanged(userId, expectedExpiresAt, record => record.AdminWarningSentAt = sentAt);

    /// <summary>Segna disabilitato l'utente scaduto solo se <c>ExpiresAt</c> coincide ancora.</summary>
    public bool MarkExpiredDisabled(Guid userId, DateTimeOffset expectedExpiresAt, DateTimeOffset disabledAt) =>
        UpdateExpiryIfUnchanged(userId, expectedExpiresAt, record => record.DisabledAt = disabledAt);

    /// <summary>Azzera <c>DisabledAt</c> senza toccare la scadenza né i flag di preavviso; true se cambiato.</summary>
    public bool ClearDisabledAt(Guid userId)
    {
        lock (_lock)
        {
            EnsureLoaded();
            if (!_users!.TryGetValue(userId, out var record) || record.DisabledAt is null)
            {
                return false;
            }

            record.DisabledAt = null;
            Persist();
            return true;
        }
    }

    /// <summary>
    /// Rimuove i record di scadenza degli utenti Jellyfin non più esistenti senza toccare lo storico
    /// <c>RedeemedBy</c> negli inviti.
    /// </summary>
    public int PruneUsers(Func<Guid, bool> userExists)
    {
        ArgumentNullException.ThrowIfNull(userExists);

        lock (_lock)
        {
            EnsureLoaded();
            var removed = _users!.Keys.Where(userId => !userExists(userId)).ToList();
            foreach (var userId in removed)
            {
                _users.Remove(userId);
            }

            if (removed.Count > 0)
            {
                Persist();
            }

            return removed.Count;
        }
    }

    private bool UpdateExpiryIfUnchanged(Guid userId, DateTimeOffset expectedExpiresAt, Action<UserExpiryRecord> apply)
    {
        lock (_lock)
        {
            EnsureLoaded();
            if (!_users!.TryGetValue(userId, out var record) || record.ExpiresAt != expectedExpiresAt)
            {
                return false;
            }

            apply(record);
            Persist();
            return true;
        }
    }

    // Chiamato solo sotto _lock.
    private bool FinalizeReservationUnsafe(RedemptionReservation reservation)
    {
        if (!_activeReservations.Remove(reservation))
        {
            return false;
        }

        _pendingUsernames.Remove(reservation.Username);

        if (_inFlightUses.TryGetValue(reservation.InviteId, out var count))
        {
            if (count <= 1)
            {
                _inFlightUses.Remove(reservation.InviteId);
            }
            else
            {
                _inFlightUses[reservation.InviteId] = count - 1;
            }
        }

        return true;
    }

    // Chiamato solo sotto _lock. Carica il file alla prima occasione.
    private void EnsureLoaded()
    {
        if (_invites is not null)
        {
            return;
        }

        var loaded = store.Load();
        var (invites, users) = InviteStore.FromFile(loaded);
        _invites = invites;
        _users = users;
        _idsByCode = new Dictionary<string, Guid>(StringComparer.OrdinalIgnoreCase);
        foreach (var (id, invite) in _invites)
        {
            _idsByCode[invite.Code] = id;
        }

        logger.LogInformation("Inviti caricati da {Path}", store.FilePath);
    }

    // Chiamato solo sotto _lock. Un errore di disco non annulla lo stato in memoria.
    private void Persist()
    {
        try
        {
            store.Save(new InviteFile
            {
                Version = InviteFile.CurrentVersion,
                Invites = _invites!.ToDictionary(pair => pair.Key.ToString("N"), pair => (InviteRecord?)pair.Value.Copy()),
                Users = _users!.ToDictionary(pair => pair.Key.ToString("N"), pair => (UserExpiryRecord?)pair.Value.Copy()),
            });
        }
        catch (Exception ex) when (ex is IOException or UnauthorizedAccessException)
        {
            logger.LogWarning(ex, "Inviti non salvati in {Path}", store.FilePath);
        }
    }
}
