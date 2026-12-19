using Jellyfin.Plugin.WonderFlixWatchParty.Account;
using Jellyfin.Plugin.WonderFlixWatchParty.Hub;
using Jellyfin.Plugin.WonderFlixWatchParty.Protocol;
using Microsoft.Extensions.Logging;

namespace Jellyfin.Plugin.WonderFlixWatchParty.Invites;

/// <summary>
/// Controllo periodico delle scadenze degli account temporanei: pulisce i
/// record degli utenti rimossi, disattiva quelli scaduti (con notifica utente
/// e admin) e manda gli avvisi preventivi separando avviso admin e promemoria
/// utente con cooldown di retry in memoria.
/// </summary>
public sealed class UserExpiryEnforcer(
    InviteRegistry registry,
    IInviteSettings settings,
    IUserProvisioner provisioner,
    IUserDirectory users,
    ContactRegistry contacts,
    AccountSender sender,
    TimeProvider time,
    ILogger<UserExpiryEnforcer> logger,
    AdminAlerts? alerts = null)
{
    /// <summary>Attesa prima di ritentare un avviso utente fallito.</summary>
    public static readonly TimeSpan RetryCooldown = TimeSpan.FromHours(1);

    private readonly Lock _lock = new();
    private readonly Dictionary<Guid, DateTimeOffset> _warningRetryAfter = [];

    /// <summary>Esegue un giro completo di verifica scadenze e avvisi preventivi.</summary>
    public async Task RunAsync(CancellationToken cancellationToken)
    {
        var allUsers = users.GetUsers();
        var userMap = allUsers.ToDictionary(u => u.Id);
        var now = time.GetUtcNow();

        // Un elenco vuoto (errore momentaneo di Jellyfin) cancellerebbe tutte le scadenze.
        if (allUsers.Count > 0)
        {
            registry.PruneUsers(userMap.ContainsKey);
        }

        PruneCooldowns(now, allUsers.Count > 0 ? userMap : null);

        var warningHours = settings.ExpiryWarningHours;
        foreach (var record in registry.GetAllUserExpiries().Values)
        {
            cancellationToken.ThrowIfCancellationRequested();

            if (!userMap.TryGetValue(record.UserId, out var user) || user.IsAdmin)
            {
                continue;
            }

            // 1. La scadenza ha sempre la precedenza: nello stesso tick non partono sia avviso sia scaduto.
            if (record.ExpiresAt <= now)
            {
                if (record.DisabledAt is null)
                {
                    if (user.Enabled)
                    {
                        var latest = registry.GetUserExpiry(record.UserId);
                        if (latest is null || latest.ExpiresAt != record.ExpiresAt || latest.DisabledAt is not null)
                        {
                            continue;
                        }

                        var disabled = await provisioner.SetUserEnabledAsync(record.UserId, false, cancellationToken).ConfigureAwait(false);
                        if (!disabled)
                        {
                            continue;
                        }
                    }

                    if (registry.MarkExpiredDisabled(record.UserId, record.ExpiresAt, now))
                    {
                        ClearRetryCooldown(record.UserId);
                        logger.LogInformation("Account scaduto {UserId} disattivato", record.UserId.ToString("N"));
                        await TryNotifyExpiredUserAsync(record, user, cancellationToken).ConfigureAwait(false);
                        if (alerts is not null)
                        {
                            await alerts.RaiseAsync(new AdminAlert(
                                "account-expired:" + Guid.NewGuid().ToString("N"),
                                InboxEntryTypes.AccountExpired,
                                Title: user.Name,
                                UserName: user.Name)).ConfigureAwait(false);
                        }
                    }
                }

                continue;
            }

            // 2. Avviso preventivo dentro la finestra configurata.
            if (warningHours <= 0 || record.ExpiresAt - now > TimeSpan.FromHours(warningHours))
            {
                continue;
            }

            // Avviso admin indipendente dai contatti e dall'esito dell'invio all'utente.
            if (record.AdminWarningSentAt is null
                && registry.MarkAdminWarningSent(record.UserId, record.ExpiresAt, now)
                && alerts is not null)
            {
                await alerts.RaiseAsync(new AdminAlert(
                    "account-expiring:" + Guid.NewGuid().ToString("N"),
                    InboxEntryTypes.AccountExpiring,
                    Title: user.Name,
                    UserName: user.Name)).ConfigureAwait(false);
            }

            // Promemoria utente indipendente dall'avviso admin.
            if (record.WarningSentAt is not null)
            {
                continue;
            }

            var mine = contacts.Get(record.UserId);
            if (sender.Targets(mine).Count == 0 || IsInRetryCooldown(record.UserId, now))
            {
                continue;
            }

            try
            {
                var sent = await sender.SendToAllAsync(
                    mine,
                    AccountMessages.AccountExpiring(record.Language, user.Name, record.ExpiresAt - now),
                    cancellationToken).ConfigureAwait(false);
                if (sent.Count > 0)
                {
                    registry.MarkWarningSent(record.UserId, record.ExpiresAt, now);
                    ClearRetryCooldown(record.UserId);
                }
                else
                {
                    SetRetryCooldown(record.UserId, now + RetryCooldown);
                }
            }
            catch (Exception ex) when (ex is not OperationCanceledException)
            {
                logger.LogWarning(ex, "Avviso di scadenza non mandato a {UserId}", record.UserId.ToString("N"));
                SetRetryCooldown(record.UserId, now + RetryCooldown);
            }
        }
    }

    private async Task TryNotifyExpiredUserAsync(
        UserExpiryRecord record, UserRef user, CancellationToken cancellationToken)
    {
        try
        {
            var mine = contacts.Get(record.UserId);
            if (sender.Targets(mine).Count == 0)
            {
                return;
            }

            await sender.SendToAllAsync(
                mine,
                AccountMessages.AccountExpired(record.Language, user.Name),
                cancellationToken).ConfigureAwait(false);
        }
        catch (Exception ex) when (ex is not OperationCanceledException)
        {
            logger.LogWarning(ex, "Avviso account scaduto non mandato a {UserId}", record.UserId.ToString("N"));
        }
    }

    private void PruneCooldowns(DateTimeOffset now, Dictionary<Guid, UserRef>? userMap)
    {
        lock (_lock)
        {
            foreach (var staleId in _warningRetryAfter
                .Where(pair => pair.Value <= now || (userMap is not null && !userMap.ContainsKey(pair.Key)))
                .Select(pair => pair.Key)
                .ToList())
            {
                _warningRetryAfter.Remove(staleId);
            }
        }
    }

    private bool IsInRetryCooldown(Guid userId, DateTimeOffset now)
    {
        lock (_lock)
        {
            return _warningRetryAfter.TryGetValue(userId, out var retryAfter) && retryAfter > now;
        }
    }

    private void SetRetryCooldown(Guid userId, DateTimeOffset retryAfter)
    {
        lock (_lock)
        {
            _warningRetryAfter[userId] = retryAfter;
        }
    }

    private void ClearRetryCooldown(Guid userId)
    {
        lock (_lock)
        {
            _warningRetryAfter.Remove(userId);
        }
    }
}
