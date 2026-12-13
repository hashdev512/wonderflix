using System.Text.Json;
using Jellyfin.Plugin.WonderFlixWatchParty.Protocol;
using Microsoft.Extensions.Logging;

namespace Jellyfin.Plugin.WonderFlixWatchParty.Hub;

/// <summary>Esito di un'azione del match: lo stato se riuscita, il motivo di un 409.</summary>
public sealed record MatchOutcome(HubStatus Status, string? Reason, MatchStateDto? State, string? RoomId = null)
{
    public static readonly MatchOutcome RateLimited = new(HubStatus.RateLimited, null, null);

    public static MatchOutcome Ok(MatchStateDto? state = null) => new(HubStatus.Ok, null, state);

    /// <summary>Un 409; roomId è la sala aperta del chiamante, solo per InAnotherRoom.</summary>
    public static MatchOutcome Conflict(string reason, string? roomId = null) => new(HubStatus.Conflict, reason, null, roomId);
}

/// <summary>
/// Le sale del match (spec P §6): in memoria, una per utente. Regole degli
/// endpoint, pescate della pila fuori dal lock, inviti, avvisi MatchUpdated
/// raggruppati e pulizia. Non conosce Jellyfin: parla con le interfacce di
/// Hub. Sicuro tra thread.
/// </summary>
public sealed class MatchService(
    MatchStackBuilder stacks,
    FriendService friends,
    IUserDirectory users,
    ISessionDirectory sessions,
    IEventSender sender,
    InboxService inbox,
    PartyDirectory parties,
    RateLimiter limiter,
    TimeProvider time,
    ILogger<MatchService> logger) : IDisposable
{
    /// <summary>Quanto un membro può restare senza sessioni WonderFlix (spec P §6.1).</summary>
    public static readonly TimeSpan MemberGrace = TimeSpan.FromSeconds(60);

    /// <summary>Senza voti né ingressi per tanto, la sala si chiude (spec P §6.1).</summary>
    public static readonly TimeSpan InactiveAfter = TimeSpan.FromHours(1);

    /// <summary>Quanto si tiene una sala chiusa, per chi si riconnette (spec P §6.1).</summary>
    public static readonly TimeSpan ClosedKept = TimeSpan.FromMinutes(5);

    /// <summary>Al più un MatchUpdated per sala ogni tanto (spec P §6.5).</summary>
    public static readonly TimeSpan PushInterval = TimeSpan.FromMilliseconds(250);

    /// <summary>Quanti inviti di una richiesta si guardano al massimo: tiene breve il lock.</summary>
    public const int MaxInvitesPerRequest = 50;

    private readonly Lock _lock = new();
    private readonly Dictionary<Guid, MatchRoom> _rooms = [];
    private readonly Dictionary<Guid, PushState> _pushes = [];

    /// <summary>Apre una sala con chi chiama come unico membro.</summary>
    public MatchOutcome Open(Guid userId)
    {
        var name = users.GetUser(userId)?.Name ?? string.Empty;
        lock (_lock)
        {
            if (OpenRoomOf(userId) is { } mine)
            {
                return MatchOutcome.Conflict(MatchReasons.InAnotherRoom, N(mine.Id));
            }

            var room = new MatchRoom(Guid.NewGuid(), userId, name, time.GetUtcNow());
            _rooms[room.Id] = room;
            logger.LogDebug("Sala del match {RoomId} aperta da {UserId}", N(room.Id), N(userId));
            return MatchOutcome.Ok(room.Snapshot());
        }
    }

    /// <summary>Lo stato, per i membri (anche di una sala chiusa da poco).</summary>
    public MatchOutcome Get(Guid userId, Guid roomId)
    {
        lock (_lock)
        {
            return _rooms.TryGetValue(roomId, out var room) && room.IsMember(userId)
                ? MatchOutcome.Ok(room.Snapshot())
                : MatchOutcome.Conflict(MatchReasons.NotMember);
        }
    }

    /// <summary>
    /// Un membro qualsiasi invita i suoi amici attivi, in attesa (spec P §6.5);
    /// gli altri id si saltano. Oltre il limite invita quelli che ci stanno e
    /// risponde RateLimited. Avviso MatchInvite e voce nella cassetta, col
    /// nome di chi invita.
    /// </summary>
    public async Task<MatchOutcome> InviteAsync(Guid userId, Guid roomId, IReadOnlyList<string>? userIds)
    {
        var targets = new List<Guid>();
        var limited = false;
        string fromName;
        Delivery? delivery;
        lock (_lock)
        {
            if (!_rooms.TryGetValue(roomId, out var room) || !room.IsOpen)
            {
                return MatchOutcome.Conflict(MatchReasons.Closed);
            }

            if (room.NameOf(userId) is not { } inviter)
            {
                return MatchOutcome.Conflict(MatchReasons.NotMember);
            }

            if (room.Phase != MatchPhases.Waiting || room.Drawing)
            {
                return MatchOutcome.Conflict(MatchReasons.Started);
            }

            var rev = room.Rev;
            foreach (var raw in (userIds ?? []).Take(MaxInvitesPerRequest))
            {
                if (!Guid.TryParse(raw, out var id) || targets.Contains(id) || room.IsMember(id))
                {
                    continue;
                }

                if (users.GetUser(id) is not { Enabled: true } || !friends.AreFriends(userId, id))
                {
                    continue;
                }

                if (!limiter.TryAcquire(N(userId), LimitTypes.Invites))
                {
                    limited = true;
                    break;
                }

                room.Invite(id);
                targets.Add(id);
            }

            fromName = inviter;
            delivery = room.Rev == rev ? null : Push(room, immediate: false);
        }

        Deliver(delivery);

        logger.LogDebug("Inviti alla sala del match {RoomId}: {Count}", N(roomId), targets.Count);
        var payload = JsonSerializer.Serialize(SocialEvent.MatchInvite(N(roomId), fromName));
        await SendAsync(targets, payload).ConfigureAwait(false);
        await inbox.AddMatchInvitesAsync(roomId, fromName, targets).ConfigureAwait(false);
        return limited ? MatchOutcome.RateLimited : MatchOutcome.Ok();
    }

    /// <summary>Entra un invitato, in attesa. Chi è già membro riceve lo stato.</summary>
    public MatchOutcome Join(Guid userId, Guid roomId)
    {
        var name = users.GetUser(userId)?.Name ?? string.Empty;
        Delivery? delivery;
        MatchStateDto state;
        lock (_lock)
        {
            if (!_rooms.TryGetValue(roomId, out var room))
            {
                return MatchOutcome.Conflict(MatchReasons.Closed);
            }

            if (room.IsOpen && !room.IsMember(userId) && OpenRoomOf(userId) is { } mine)
            {
                return MatchOutcome.Conflict(MatchReasons.InAnotherRoom, N(mine.Id));
            }

            var rev = room.Rev;
            if (room.Join(userId, name, time.GetUtcNow()) is { } reason)
            {
                return MatchOutcome.Conflict(reason);
            }

            delivery = room.Rev == rev ? null : Push(room, immediate: false);
            state = room.Snapshot();
        }

        Deliver(delivery);
        return MatchOutcome.Ok(state);
    }

    /// <summary>
    /// Esce chi chiama; se ha aperto la sala, la sala si chiude per tutti
    /// (spec P §6.1). Una sala sconosciuta o già chiusa non cambia.
    /// </summary>
    public void Leave(Guid userId, Guid roomId)
    {
        Delivery? delivery = null;
        lock (_lock)
        {
            if (_rooms.TryGetValue(roomId, out var room) && room.IsOpen && room.IsMember(userId))
            {
                if (userId == room.CreatorId)
                {
                    room.Close(MatchClosedReasons.CreatorLeft, null, time.GetUtcNow());
                    logger.LogDebug("Sala del match {RoomId} chiusa: {Reason}", N(roomId), MatchClosedReasons.CreatorLeft);
                }
                else
                {
                    room.Remove(userId);
                }

                delivery = Push(room, immediate: false);
            }
        }

        Deliver(delivery);
    }

    /// <summary>
    /// "Inizia" (spec P §6.2): solo chi ha aperto, in attesa, con almeno
    /// MinMembers membri. La pila si pesca fuori dal lock (piano 22a,
    /// decisione 3); se intanto la sala si chiude, la pescata si butta.
    /// </summary>
    public MatchOutcome Start(Guid userId, Guid roomId, MatchFilters filters)
    {
        IReadOnlyList<Guid> members;
        lock (_lock)
        {
            if (!_rooms.TryGetValue(roomId, out var room) || !room.IsOpen)
            {
                return MatchOutcome.Conflict(MatchReasons.Closed);
            }

            if (room.CreatorId != userId)
            {
                return MatchOutcome.Conflict(MatchReasons.NotCreator);
            }

            if (room.Phase != MatchPhases.Waiting || room.Drawing)
            {
                return MatchOutcome.Conflict(MatchReasons.Started);
            }

            if (room.MemberCount < MatchRoom.MinMembers)
            {
                return MatchOutcome.Conflict(MatchReasons.NotEnoughMembers);
            }

            room.Drawing = true;
            members = room.MemberIds;
        }

        var stack = DrawOrRelease(roomId, userId, members, filters, []);

        Delivery? delivery;
        MatchStateDto state;
        lock (_lock)
        {
            if (!_rooms.TryGetValue(roomId, out var room) || !room.IsOpen)
            {
                return MatchOutcome.Conflict(MatchReasons.Closed);
            }

            room.Drawing = false;
            room.Start(filters, stack, time.GetUtcNow());
            delivery = Push(room, immediate: false);
            state = room.Snapshot();
        }

        Deliver(delivery);
        return MatchOutcome.Ok(state);
    }

    /// <summary>
    /// Il voto di un membro per il suo prossimo titolo (spec P §6.3). Il
    /// limite (4 al secondo per utente) si controlla prima del lock.
    /// </summary>
    public MatchOutcome Vote(Guid userId, Guid roomId, Guid itemId, bool yes)
    {
        if (!limiter.TryAcquire(N(userId), LimitTypes.MatchVotes))
        {
            return MatchOutcome.RateLimited;
        }

        Delivery? delivery;
        lock (_lock)
        {
            if (!_rooms.TryGetValue(roomId, out var room))
            {
                return MatchOutcome.Conflict(MatchReasons.Closed);
            }

            if (room.Vote(userId, itemId, yes, time.GetUtcNow()) is { } reason)
            {
                return MatchOutcome.Conflict(reason);
            }

            delivery = Push(room, immediate: false);
        }

        Deliver(delivery);
        return MatchOutcome.Ok();
    }

    /// <summary>
    /// "Altri 30" (spec P §6.3): solo chi ha aperto, quando tutti hanno
    /// finito; stessi filtri, senza i titoli già mostrati. Pesca fuori dal
    /// lock come Start.
    /// </summary>
    public MatchOutcome More(Guid userId, Guid roomId)
    {
        IReadOnlyList<Guid> members;
        MatchFilters filters;
        IReadOnlyCollection<Guid> shown;
        lock (_lock)
        {
            if (!_rooms.TryGetValue(roomId, out var room) || !room.IsOpen)
            {
                return MatchOutcome.Conflict(MatchReasons.Closed);
            }

            if (room.CreatorId != userId)
            {
                return MatchOutcome.Conflict(MatchReasons.NotCreator);
            }

            if (room.Phase != MatchPhases.Voting || room.Filters is null)
            {
                return MatchOutcome.Conflict(MatchReasons.NotStarted);
            }

            if (room.Drawing || !room.AllFinished)
            {
                return MatchOutcome.Conflict(MatchReasons.NotFinished);
            }

            room.Drawing = true;
            members = room.MemberIds;
            filters = room.Filters;
            shown = room.Shown.ToHashSet();
        }

        var more = DrawOrRelease(roomId, userId, members, filters, shown);

        Delivery? delivery = null;
        MatchStateDto state;
        lock (_lock)
        {
            if (!_rooms.TryGetValue(roomId, out var room) || !room.IsOpen)
            {
                return MatchOutcome.Conflict(MatchReasons.Closed);
            }

            room.Drawing = false;
            if (room.AddToStack(more, time.GetUtcNow()))
            {
                delivery = Push(room, immediate: false);
            }

            state = room.Snapshot();
        }

        Deliver(delivery);
        return MatchOutcome.Ok(state);
    }

    /// <summary>
    /// Avvio del party (spec P §6.6): solo chi ha aperto, in votazione, con
    /// un party registrato da lui. I membri vedono il party privato (Grant),
    /// la sala si chiude con PartyGroupId e l'avviso parte subito.
    /// </summary>
    public MatchOutcome Party(Guid userId, Guid roomId, Guid groupId)
    {
        Delivery? delivery;
        lock (_lock)
        {
            if (!_rooms.TryGetValue(roomId, out var room) || !room.IsOpen)
            {
                return MatchOutcome.Conflict(MatchReasons.Closed);
            }

            if (room.CreatorId != userId)
            {
                return MatchOutcome.Conflict(MatchReasons.NotCreator);
            }

            if (room.Phase != MatchPhases.Voting)
            {
                return MatchOutcome.Conflict(MatchReasons.NotStarted);
            }

            if (parties.Get(groupId) is not { } party || party.CreatorId != userId)
            {
                return MatchOutcome.Conflict(MatchReasons.NotYourParty);
            }

            parties.Grant(groupId, room.MemberIds.Where(id => id != userId));
            room.Close(MatchClosedReasons.PartyStarted, groupId, time.GetUtcNow());
            delivery = Push(room, immediate: true);
        }

        logger.LogDebug("Sala del match {RoomId} chiusa: party {GroupId}", N(roomId), N(groupId));
        Deliver(delivery);
        return MatchOutcome.Ok();
    }

    /// <summary>
    /// La pulizia (spec P §6.1): membri senza sessioni WonderFlix da
    /// MemberGrace (per chi ha aperto si chiude la sala), sale senza attività
    /// da InactiveAfter, sale chiuse da ClosedKept. Restituisce quanti cambi.
    /// </summary>
    public int Cleanup()
    {
        var online = sessions.GetAppSessions().Select(s => s.UserId).ToHashSet();
        var now = time.GetUtcNow();
        var deliveries = new List<Delivery>();
        var changes = 0;
        lock (_lock)
        {
            foreach (var room in _rooms.Values.ToList())
            {
                if (!room.IsOpen)
                {
                    if (now - room.ClosedAt!.Value >= ClosedKept)
                    {
                        _rooms.Remove(room.Id);
                        if (_pushes.Remove(room.Id, out var push))
                        {
                            push.Timer?.Dispose();
                        }

                        changes++;
                    }

                    continue;
                }

                var rev = room.Rev;
                var absent = room.Absent(online, now, MemberGrace);
                if (absent.Contains(room.CreatorId))
                {
                    room.Close(MatchClosedReasons.CreatorLeft, null, now);
                }
                else
                {
                    foreach (var userId in absent)
                    {
                        room.Remove(userId);
                    }
                }

                if (room.IsOpen && now - room.LastActivityAt >= InactiveAfter)
                {
                    room.Close(MatchClosedReasons.Inactive, null, now);
                }

                if (room.Rev != rev)
                {
                    changes++;
                    if (!room.IsOpen)
                    {
                        logger.LogDebug("Sala del match {RoomId} chiusa: {Reason}", N(room.Id), room.ClosedReason);
                    }

                    if (Push(room, immediate: false) is { } delivery)
                    {
                        deliveries.Add(delivery);
                    }
                }
            }
        }

        foreach (var delivery in deliveries)
        {
            Deliver(delivery);
        }

        return changes;
    }

    public void Dispose()
    {
        lock (_lock)
        {
            foreach (var push in _pushes.Values)
            {
                push.Timer?.Dispose();
            }

            _pushes.Clear();
        }
    }

    // Pesca fuori dal lock; se lancia, la sala non resta con Drawing acceso.
    private IReadOnlyList<Guid> DrawOrRelease(
        Guid roomId, Guid creatorId, IReadOnlyList<Guid> members, MatchFilters filters, IReadOnlyCollection<Guid> exclude)
    {
        try
        {
            return stacks.Draw(creatorId, members, filters, exclude);
        }
        catch
        {
            lock (_lock)
            {
                if (_rooms.TryGetValue(roomId, out var room))
                {
                    room.Drawing = false;
                }
            }

            throw;
        }
    }

    // Solo sotto _lock. La sala aperta di cui l'utente è membro.
    private MatchRoom? OpenRoomOf(Guid userId) =>
        _rooms.Values.FirstOrDefault(room => room.IsOpen && room.IsMember(userId));

    // Solo sotto _lock. Spec P §6.5: il primo cambio dopo una pausa parte
    // subito; quelli dentro PushInterval aspettano il timer e partono con
    // l'ultimo stato. immediate manda subito (avvio del party).
    private Delivery? Push(MatchRoom room, bool immediate)
    {
        if (!_pushes.TryGetValue(room.Id, out var push))
        {
            push = new PushState();
            _pushes[room.Id] = push;
        }

        var now = time.GetUtcNow();
        if (immediate || (push.Timer is null && (push.LastAt is not { } last || now - last >= PushInterval)))
        {
            push.Timer?.Dispose();
            push.Timer = null;
            push.LastAt = now;
            return new Delivery(room.Snapshot(), room.MemberIds);
        }

        if (push.Timer is null)
        {
            var roomId = room.Id;
            push.Timer = time.CreateTimer(_ => FirePush(roomId), null, push.LastAt!.Value + PushInterval - now, Timeout.InfiniteTimeSpan);
        }

        return null;
    }

    private void FirePush(Guid roomId)
    {
        Delivery? delivery = null;
        lock (_lock)
        {
            if (_pushes.TryGetValue(roomId, out var push))
            {
                push.Timer?.Dispose();
                push.Timer = null;
                push.LastAt = time.GetUtcNow();
                if (_rooms.TryGetValue(roomId, out var room))
                {
                    delivery = new Delivery(room.Snapshot(), room.MemberIds);
                }
            }
        }

        Deliver(delivery);
    }

    // Fuori dal lock: le sessioni e gli invii passano da Jellyfin.
    private void Deliver(Delivery? delivery)
    {
        if (delivery is null)
        {
            return;
        }

        var payload = JsonSerializer.Serialize(SocialEvent.MatchUpdated(delivery.State));
        _ = SendAsync(delivery.UserIds, payload);
    }

    private async Task SendAsync(IReadOnlyCollection<Guid> userIds, string payload)
    {
        if (userIds.Count == 0)
        {
            return;
        }

        IReadOnlyList<string> targets;
        try
        {
            targets = sessions.GetAppSessions().Where(s => userIds.Contains(s.UserId)).Select(s => s.SessionId).ToList();
        }
        catch (Exception ex)
        {
            logger.LogWarning(ex, "Sessioni per gli avvisi del match non lette");
            return;
        }

        foreach (var sessionId in targets)
        {
            try
            {
                // Mai il token della richiesta: l'avviso non si ferma con lei.
                await sender.TrySendAsync(sessionId, payload, CancellationToken.None).ConfigureAwait(false);
            }
            catch (Exception ex) when (ex is not OperationCanceledException)
            {
                logger.LogWarning(ex, "Avviso del match non inviato alla sessione {SessionId}", sessionId);
            }
        }
    }

    private static string N(Guid id) => id.ToString("N");

    private sealed record Delivery(MatchStateDto State, IReadOnlyList<Guid> UserIds);

    private sealed class PushState
    {
        public DateTimeOffset? LastAt { get; set; }

        public ITimer? Timer { get; set; }
    }
}
