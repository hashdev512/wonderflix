using Jellyfin.Plugin.WonderFlixWatchParty.Account;
using Jellyfin.Plugin.WonderFlixWatchParty.Hub;
using Jellyfin.Plugin.WonderFlixWatchParty.Protocol;
using Microsoft.Extensions.Logging;

namespace Jellyfin.Plugin.WonderFlixWatchParty.Invites;

/// <summary>
/// Logica di business degli inviti: lookup e riscatto pubblici con limiti di
/// frequenza, CRUD admin, impostazioni globali e gestione manuale di scadenza
/// e attivazione utenti.
/// </summary>
public sealed class InviteService(
    InviteRegistry registry,
    IInviteSettings settings,
    IUserProvisioner provisioner,
    IUserDirectory users,
    ContactRegistry contacts,
    IDiscordSender discord,
    IAccountSettings accountSettings,
    RateLimiter limiter,
    TimeProvider time,
    ILogger<InviteService> logger,
    AdminAlerts? alerts = null)
{
    /// <summary>Lunghezza massima del nome utente accettato al riscatto.</summary>
    public const int MaxUsernameLength = 64;

    private const int MaxGeneratedCodeAttempts = 5;

    private readonly Lock _lookupLock = new();
    private readonly Lock _redeemLock = new();

    /// <summary>
    /// Restituisce i soli dettagli pubblici di un link d'invito attivo
    /// (senza etichetta, modello o storico riscatti).
    /// </summary>
    public InviteResult<PublicInviteDto> GetPublic(string? code, string remoteIp)
    {
        var ipKey = NormalizeIp(remoteIp);
        lock (_lookupLock)
        {
            if (limiter.IsLimited(PasswordRecovery.EveryoneKey, LimitTypes.InviteLookupGlobal)
                || limiter.IsLimited(ipKey, LimitTypes.InviteLookupIp))
            {
                return InviteResult<PublicInviteDto>.Fail(InviteError.RateLimited);
            }

            limiter.TryAcquire(PasswordRecovery.EveryoneKey, LimitTypes.InviteLookupGlobal);
            limiter.TryAcquire(ipKey, LimitTypes.InviteLookupIp);
        }

        if (InviteRules.CleanSlug(code) is not { } slug)
        {
            return InviteResult<PublicInviteDto>.Fail(InviteError.InvalidInvite);
        }

        var invite = registry.GetInviteByCode(slug);
        if (invite is null)
        {
            return InviteResult<PublicInviteDto>.Fail(InviteError.InvalidInvite);
        }

        if (CheckInviteStatus(invite, time.GetUtcNow()) is { } statusError)
        {
            return InviteResult<PublicInviteDto>.Fail(statusError);
        }

        if (!TryResolveTemplate(invite, out _))
        {
            return InviteResult<PublicInviteDto>.Fail(InviteError.TemplateMissing);
        }

        return InviteResult<PublicInviteDto>.Ok(new PublicInviteDto(
            invite.Code,
            invite.ExpiresAt,
            invite.UserDurationMinutes,
            new AccountChannelsDto(accountSettings.IsDiscordConfigured(), accountSettings.IsEmailConfigured()),
            PasswordRecovery.MinPasswordLength));
    }

    /// <summary>
    /// Riscatta un link d'invito creando un nuovo utente Jellyfin. Lo stato
    /// dell'invito viene controllato prima della disponibilità del nome per
    /// evitare enumerazione utenti; dalla creazione in poi l'operazione non è
    /// annullabile per evitare utenti orfani non tracciati.
    /// </summary>
    public async Task<InviteResult<RedeemInviteResponse>> RedeemAsync(
        string? code,
        RedeemInviteRequest? request,
        string remoteIp,
        CancellationToken cancellationToken)
    {
        var ipKey = NormalizeIp(remoteIp);
        lock (_redeemLock)
        {
            if (limiter.IsLimited(PasswordRecovery.EveryoneKey, LimitTypes.InviteRedeemGlobal)
                || limiter.IsLimited(ipKey, LimitTypes.InviteRedeemIp)
                || limiter.IsLimited(ipKey, LimitTypes.InviteRedeemFail))
            {
                return InviteResult<RedeemInviteResponse>.Fail(InviteError.RateLimited);
            }

            limiter.TryAcquire(PasswordRecovery.EveryoneKey, LimitTypes.InviteRedeemGlobal);
            limiter.TryAcquire(ipKey, LimitTypes.InviteRedeemIp);
        }

        if (request is null || InviteRules.CleanSlug(code) is not { } slug)
        {
            return FailRedeem(ipKey, InviteError.InvalidInvite);
        }

        var invite = registry.GetInviteByCode(slug);
        if (invite is null)
        {
            return FailRedeem(ipKey, InviteError.InvalidInvite);
        }

        if (CheckInviteStatus(invite, time.GetUtcNow()) is { } statusError)
        {
            return FailRedeem(ipKey, statusError);
        }

        if (CleanUsername(request.Username) is not { } username)
        {
            return FailRedeem(ipKey, InviteError.InvalidUsername);
        }

        var password = request.Password;
        if (password is null
            || password.Length < PasswordRecovery.MinPasswordLength
            || password.Length > PasswordRecovery.MaxPasswordLength)
        {
            return FailRedeem(ipKey, InviteError.WeakPassword);
        }

        string? cleanedEmail = null;
        if (!string.IsNullOrWhiteSpace(request.Email))
        {
            if (!accountSettings.IsEmailConfigured())
            {
                return FailRedeem(ipKey, InviteError.ChannelOff);
            }

            cleanedEmail = ContactLinking.CleanEmail(request.Email);
            if (cleanedEmail is null)
            {
                return FailRedeem(ipKey, InviteError.InvalidEmail);
            }
        }

        string? cleanedDiscord = null;
        if (!string.IsNullOrWhiteSpace(request.Discord))
        {
            if (!accountSettings.IsDiscordConfigured())
            {
                return FailRedeem(ipKey, InviteError.ChannelOff);
            }

            cleanedDiscord = ContactLinking.CleanDiscordName(request.Discord);
            if (cleanedDiscord is null)
            {
                return FailRedeem(ipKey, InviteError.InvalidDiscord);
            }
        }

        if (!TryResolveTemplate(invite, out _))
        {
            return FailRedeem(ipKey, InviteError.TemplateMissing);
        }

        if (provisioner.UserExistsByName(username))
        {
            return FailRedeem(ipKey, InviteError.UsernameTaken);
        }

        DiscordMember? resolvedDiscord = null;
        if (cleanedDiscord is not null)
        {
            var lookup = await discord.FindMemberAsync(cleanedDiscord, cancellationToken).ConfigureAwait(false);
            if (lookup.Failed)
            {
                return FailRedeem(ipKey, InviteError.SendFailed);
            }

            if (lookup.Member is null)
            {
                return FailRedeem(ipKey, InviteError.MemberNotFound);
            }

            if (!DiscordIds.IsSnowflake(lookup.Member.Id) || string.IsNullOrWhiteSpace(lookup.Member.Username))
            {
                return FailRedeem(ipKey, InviteError.SendFailed);
            }

            resolvedDiscord = lookup.Member;
        }

        var defaultTemplate = settings.HasInvalidDefaultTemplate
            ? (Guid?)Guid.Empty
            : settings.DefaultTemplateUserId;
        var now = time.GetUtcNow();
        if (!registry.TryReserveRedemption(slug, username, defaultTemplate, now, out var reservation, out var reserveFailure)
            || reservation is null)
        {
            return FailRedeem(ipKey, MapReserveFailure(reserveFailure));
        }

        var committed = false;
        try
        {
            if (reservation.EffectiveTemplateUserId == Guid.Empty
                || (reservation.EffectiveTemplateUserId is { } tid && !provisioner.TemplateExists(tid)))
            {
                return FailRedeem(ipKey, InviteError.TemplateMissing);
            }

            if (provisioner.UserExistsByName(username))
            {
                return FailRedeem(ipKey, InviteError.UsernameTaken);
            }

            // Dalla creazione in poi non si propaga il CancellationToken del client: un
            // disconnect HTTP non deve lasciare un utente Jellyfin orfano senza scadenza.
            var created = await provisioner.CreateUserAsync(
                username, password, reservation.EffectiveTemplateUserId, CancellationToken.None).ConfigureAwait(false);
            if (created.Failure is not null || created.UserId is not { } userId)
            {
                return FailRedeem(ipKey, MapProvisionFailure(created.Failure));
            }

            var committedAt = time.GetUtcNow();
            var language = AccountMessages.IsEnglish(request.Language) ? "en" : "it";
            registry.CommitRedemption(reservation, userId, username, language, committedAt);
            committed = true;

            SaveOptionalContacts(userId, cleanedEmail, resolvedDiscord, committedAt);

            if (alerts is not null)
            {
                _ = alerts.RaiseAsync(new AdminAlert(
                    "invite:" + Guid.NewGuid().ToString("N"),
                    InboxEntryTypes.InviteUsed,
                    Title: reservation.InviteLabel ?? string.Empty,
                    UserName: username));
            }

            logger.LogInformation("Account {UserId} creato tramite invito", userId.ToString("N"));
            var expiresAt = reservation.UserDurationMinutes is { } minutes
                ? committedAt.AddMinutes(minutes)
                : (DateTimeOffset?)null;
            return InviteResult<RedeemInviteResponse>.Ok(
                new RedeemInviteResponse(userId.ToString("N"), username, expiresAt));
        }
        finally
        {
            if (!committed)
            {
                registry.ReleaseReservation(reservation);
            }
        }
    }

    /// <summary>Panoramica admin con tutti gli inviti e le impostazioni correnti.</summary>
    public AdminInvitesOverviewDto Overview()
    {
        var now = time.GetUtcNow();
        var settingsDto = BuildSettingsDto();
        var invites = registry.GetInvites()
            .Select(i => MapInviteDto(i, now, settingsDto.DefaultTemplateMissing))
            .ToList();
        return new AdminInvitesOverviewDto(invites, settingsDto);
    }

    /// <summary>Crea un nuovo link d'invito (generando un codice casuale se omesso).</summary>
    public InviteResult<AdminInviteDto> Create(CreateInviteRequest? request, Guid adminId)
    {
        if (request is null
            || !InviteRules.TryCleanLabel(request.Label, out var label)
            || !InviteRules.IsValidMaxUses(request.MaxUses)
            || !InviteRules.IsValidDurationMinutes(request.UserDurationMinutes)
            || !InviteRules.ParseTemplateUserId(request.TemplateUserId, out var templateUserId))
        {
            return InviteResult<AdminInviteDto>.Fail(InviteError.InvalidSettings);
        }

        if (templateUserId is { } tid && !provisioner.TemplateExists(tid))
        {
            return InviteResult<AdminInviteDto>.Fail(InviteError.TemplateMissing);
        }

        var now = time.GetUtcNow();
        InviteRecord record;
        if (!string.IsNullOrWhiteSpace(request.Code))
        {
            if (InviteRules.CleanSlug(request.Code) is not { } slug)
            {
                return InviteResult<AdminInviteDto>.Fail(InviteError.InvalidCode);
            }

            record = NewInviteRecord(slug, label, request.ExpiresAt, request.MaxUses, request.UserDurationMinutes, templateUserId, now);
            var status = registry.CreateInvite(record);
            if (status == InviteRegistryStatus.CodeTaken)
            {
                return InviteResult<AdminInviteDto>.Fail(InviteError.CodeTaken);
            }

            if (status != InviteRegistryStatus.Ok)
            {
                return InviteResult<AdminInviteDto>.Fail(InviteError.InvalidSettings);
            }
        }
        else
        {
            InviteRecord? created = null;
            for (var attempt = 0; attempt < MaxGeneratedCodeAttempts; attempt++)
            {
                var candidate = NewInviteRecord(
                    InviteRules.GenerateCode(),
                    label,
                    request.ExpiresAt,
                    request.MaxUses,
                    request.UserDurationMinutes,
                    templateUserId,
                    now);
                var status = registry.CreateInvite(candidate);
                if (status == InviteRegistryStatus.Ok)
                {
                    created = candidate;
                    break;
                }

                if (status != InviteRegistryStatus.CodeTaken)
                {
                    return InviteResult<AdminInviteDto>.Fail(InviteError.InvalidSettings);
                }
            }

            if (created is null)
            {
                return InviteResult<AdminInviteDto>.Fail(InviteError.CodeTaken);
            }

            record = created;
        }

        logger.LogInformation(
            "Invito {InviteId} creato dall'admin {AdminId}", record.Id.ToString("N"), AdminCaller.Describe(adminId));
        return InviteResult<AdminInviteDto>.Ok(MapInviteDto(record, now, IsDefaultTemplateMissing()));
    }

    /// <summary>Aggiorna un invito esistente preservando usi, storico riscatti e prenotazioni in volo.</summary>
    public InviteResult<AdminInviteDto> Update(Guid inviteId, UpdateInviteRequest? request, Guid adminId)
    {
        if (request is null
            || !InviteRules.TryCleanLabel(request.Label, out var label)
            || !InviteRules.IsValidMaxUses(request.MaxUses)
            || !InviteRules.IsValidDurationMinutes(request.UserDurationMinutes)
            || !InviteRules.ParseTemplateUserId(request.TemplateUserId, out var templateUserId))
        {
            return InviteResult<AdminInviteDto>.Fail(InviteError.InvalidSettings);
        }

        if (InviteRules.CleanSlug(request.Code) is not { } slug)
        {
            return InviteResult<AdminInviteDto>.Fail(InviteError.InvalidCode);
        }

        if (templateUserId is { } tid && !provisioner.TemplateExists(tid))
        {
            return InviteResult<AdminInviteDto>.Fail(InviteError.TemplateMissing);
        }

        if (inviteId == Guid.Empty || registry.GetInviteById(inviteId) is null)
        {
            return InviteResult<AdminInviteDto>.Fail(InviteError.UnknownInvite);
        }

        var status = registry.UpdateInvite(
            inviteId,
            slug,
            label,
            request.ExpiresAt,
            request.MaxUses,
            request.UserDurationMinutes,
            templateUserId,
            request.Revoked);
        if (status == InviteRegistryStatus.NotFound)
        {
            return InviteResult<AdminInviteDto>.Fail(InviteError.UnknownInvite);
        }

        if (status == InviteRegistryStatus.CodeTaken)
        {
            return InviteResult<AdminInviteDto>.Fail(InviteError.CodeTaken);
        }

        if (status != InviteRegistryStatus.Ok)
        {
            return InviteResult<AdminInviteDto>.Fail(InviteError.InvalidSettings);
        }

        var updated = registry.GetInviteById(inviteId);
        if (updated is null)
        {
            return InviteResult<AdminInviteDto>.Fail(InviteError.UnknownInvite);
        }

        logger.LogInformation(
            "Invito {InviteId} aggiornato dall'admin {AdminId}", inviteId.ToString("N"), AdminCaller.Describe(adminId));
        return InviteResult<AdminInviteDto>.Ok(MapInviteDto(updated, time.GetUtcNow(), IsDefaultTemplateMissing()));
    }

    /// <summary>Elimina un invito dal registro; eventuali riscatti in volo restano coerenti.</summary>
    public InviteError? Delete(Guid inviteId, Guid adminId)
    {
        if (!registry.DeleteInvite(inviteId))
        {
            return InviteError.UnknownInvite;
        }

        logger.LogInformation(
            "Invito {InviteId} eliminato dall'admin {AdminId}", inviteId.ToString("N"), AdminCaller.Describe(adminId));
        return null;
    }

    /// <summary>Valida e salva le impostazioni globali degli inviti.</summary>
    public InviteResult<InviteSettingsDto> UpdateSettings(UpdateInviteSettingsRequest? request, Guid adminId)
    {
        if (request is null
            || !InviteRules.CleanPublicUrl(request.PublicUrl, out var publicUrl)
            || !InviteRules.ParseTemplateUserId(request.DefaultTemplateUserId, out var defaultTemplateUserId)
            || request.ExpiryWarningHours is < InviteRules.MinWarningHours or > InviteRules.MaxWarningHours)
        {
            return InviteResult<InviteSettingsDto>.Fail(InviteError.InvalidSettings);
        }

        if (defaultTemplateUserId is { } tid && !provisioner.TemplateExists(tid))
        {
            return InviteResult<InviteSettingsDto>.Fail(InviteError.TemplateMissing);
        }

        settings.Update(publicUrl, defaultTemplateUserId, request.ExpiryWarningHours);
        logger.LogInformation("Impostazioni inviti aggiornate dall'admin {AdminId}", AdminCaller.Describe(adminId));
        return InviteResult<InviteSettingsDto>.Ok(BuildSettingsDto());
    }

    /// <summary>Imposta, estende o rimuove la scadenza di un utente non admin e diverso dal chiamante.</summary>
    public async Task<InviteError?> SetUserExpiryAsync(
        Guid userId, DateTimeOffset? expiresAt, bool reEnable, Guid adminId)
    {
        var user = users.GetUser(userId);
        if (user is null)
        {
            return InviteError.UnknownUser;
        }

        if (user.IsAdmin || userId == adminId)
        {
            return InviteError.NotAllowed;
        }

        if (expiresAt is null)
        {
            registry.RemoveUserExpiry(userId);
            logger.LogInformation(
                "Scadenza di {UserId} rimossa dall'admin {AdminId}", userId.ToString("N"), AdminCaller.Describe(adminId));
            return null;
        }

        if (expiresAt <= time.GetUtcNow())
        {
            return InviteError.InvalidSettings;
        }

        var clearDisabledAt = user.Enabled;
        if (reEnable && !user.Enabled)
        {
            if (!await provisioner.SetUserEnabledAsync(userId, true, CancellationToken.None).ConfigureAwait(false))
            {
                return InviteError.UnknownUser;
            }

            clearDisabledAt = true;
        }

        registry.SetUserExpiry(userId, expiresAt.Value, clearDisabledAt);
        logger.LogInformation(
            "Scadenza di {UserId} aggiornata dall'admin {AdminId}", userId.ToString("N"), AdminCaller.Describe(adminId));
        return null;
    }

    /// <summary>
    /// Abilita o disabilita un utente non admin e diverso dal chiamante. Se lo
    /// riabilita mentre ha una scadenza già passata, rimuove la scadenza per
    /// evitare che il controllo periodico lo disattivi subito di nuovo.
    /// </summary>
    public async Task<InviteError?> SetUserEnabledAsync(Guid userId, bool enabled, Guid adminId)
    {
        var user = users.GetUser(userId);
        if (user is null)
        {
            return InviteError.UnknownUser;
        }

        if (user.IsAdmin || userId == adminId)
        {
            return InviteError.NotAllowed;
        }

        if (!await provisioner.SetUserEnabledAsync(userId, enabled, CancellationToken.None).ConfigureAwait(false))
        {
            return InviteError.UnknownUser;
        }

        if (enabled)
        {
            var expiry = registry.GetUserExpiry(userId);
            if (expiry is not null)
            {
                if (expiry.ExpiresAt <= time.GetUtcNow())
                {
                    registry.RemoveUserExpiry(userId);
                }
                else if (expiry.DisabledAt is not null)
                {
                    registry.ClearDisabledAt(userId);
                }
            }
        }

        logger.LogInformation(
            "Stato attivo di {UserId} impostato a {Enabled} dall'admin {AdminId}",
            userId.ToString("N"),
            enabled,
            AdminCaller.Describe(adminId));
        return null;
    }

    private InviteError? CheckInviteStatus(InviteRecord invite, DateTimeOffset now) =>
        InviteRules.ComputeStatus(invite, registry.GetInFlightUses(invite.Id), now) switch
        {
            InviteRules.StatusRevoked => InviteError.InviteRevoked,
            InviteRules.StatusExpired => InviteError.InviteExpired,
            InviteRules.StatusExhausted => InviteError.InviteExhausted,
            _ => null,
        };

    private bool TryResolveTemplate(InviteRecord invite, out Guid? effectiveTemplateId)
    {
        effectiveTemplateId = invite.TemplateUserId
            ?? (settings.HasInvalidDefaultTemplate ? Guid.Empty : settings.DefaultTemplateUserId);
        if (effectiveTemplateId == Guid.Empty)
        {
            return false;
        }

        if (effectiveTemplateId is { } tid && !provisioner.TemplateExists(tid))
        {
            return false;
        }

        return true;
    }

    private bool IsDefaultTemplateMissing() =>
        settings.HasInvalidDefaultTemplate
        || (settings.DefaultTemplateUserId is { } tid && !provisioner.TemplateExists(tid));

    private InviteSettingsDto BuildSettingsDto()
    {
        var defaultId = settings.HasInvalidDefaultTemplate ? null : settings.DefaultTemplateUserId;
        var defaultMissing = settings.HasInvalidDefaultTemplate
            || (defaultId is { } tid && !provisioner.TemplateExists(tid));
        var defaultUserName = defaultId is { } id && !defaultMissing ? users.GetUser(id)?.Name : null;
        return new InviteSettingsDto(
            settings.PublicUrl,
            defaultId?.ToString("N"),
            defaultUserName,
            defaultMissing,
            settings.ExpiryWarningHours);
    }

    private AdminInviteDto MapInviteDto(InviteRecord invite, DateTimeOffset now, bool defaultTemplateMissing)
    {
        bool templateMissing;
        string? templateUserName;
        if (invite.TemplateUserId is { } tid)
        {
            templateMissing = !provisioner.TemplateExists(tid);
            templateUserName = templateMissing ? null : users.GetUser(tid)?.Name;
        }
        else
        {
            templateMissing = defaultTemplateMissing;
            templateUserName = null;
        }

        var status = InviteRules.ComputeStatus(invite, registry.GetInFlightUses(invite.Id), now);
        var redeemedBy = invite.RedeemedBy
            .Select(r => new InviteRedemptionDto(r.UserId.ToString("N"), r.Username, r.RedeemedAt))
            .ToList();
        return new AdminInviteDto(
            invite.Id.ToString("N"),
            invite.Code,
            invite.Label,
            invite.CreatedAt,
            invite.ExpiresAt,
            invite.MaxUses,
            invite.Uses,
            invite.UserDurationMinutes,
            invite.TemplateUserId?.ToString("N"),
            templateUserName,
            templateMissing,
            invite.Revoked,
            status,
            redeemedBy);
    }

    private void SaveOptionalContacts(Guid userId, string? email, DiscordMember? discordMember, DateTimeOffset verifiedAt)
    {
        if (email is not null)
        {
            try
            {
                contacts.SetEmail(userId, new EmailContact { Address = email, VerifiedAt = verifiedAt });
            }
            catch (Exception ex)
            {
                logger.LogWarning(ex, "Email iniziale non salvata per {UserId}", userId.ToString("N"));
            }
        }

        if (discordMember is not null)
        {
            try
            {
                contacts.SetDiscord(userId, new DiscordContact
                {
                    Id = discordMember.Id,
                    Name = discordMember.Username.Trim(),
                    VerifiedAt = verifiedAt,
                });
            }
            catch (Exception ex)
            {
                logger.LogWarning(ex, "Discord iniziale non salvato per {UserId}", userId.ToString("N"));
            }
        }
    }

    private InviteResult<RedeemInviteResponse> FailRedeem(string ipKey, InviteError error)
    {
        lock (_redeemLock)
        {
            limiter.TryAcquire(ipKey, LimitTypes.InviteRedeemFail);
        }

        return InviteResult<RedeemInviteResponse>.Fail(error);
    }

    private static InviteRecord NewInviteRecord(
        string code,
        string? label,
        DateTimeOffset? expiresAt,
        int? maxUses,
        int? userDurationMinutes,
        Guid? templateUserId,
        DateTimeOffset now) => new()
        {
            Id = Guid.NewGuid(),
            Code = code,
            Label = label,
            CreatedAt = now,
            ExpiresAt = expiresAt,
            MaxUses = maxUses,
            Uses = 0,
            UserDurationMinutes = userDurationMinutes,
            TemplateUserId = templateUserId,
            Revoked = false,
            RedeemedBy = [],
        };

    private static InviteError MapReserveFailure(InviteReserveFailure? failure) => failure switch
    {
        InviteReserveFailure.Revoked => InviteError.InviteRevoked,
        InviteReserveFailure.Expired => InviteError.InviteExpired,
        InviteReserveFailure.Exhausted => InviteError.InviteExhausted,
        InviteReserveFailure.UsernamePending => InviteError.UsernameTaken,
        _ => InviteError.InvalidInvite,
    };

    private static InviteError MapProvisionFailure(ProvisionFailure? failure) => failure switch
    {
        ProvisionFailure.UsernameTaken => InviteError.UsernameTaken,
        ProvisionFailure.InvalidUsername => InviteError.InvalidUsername,
        ProvisionFailure.TemplateMissing => InviteError.TemplateMissing,
        _ => InviteError.InvalidInvite,
    };

    private static string? CleanUsername(string? raw)
    {
        if (raw is null)
        {
            return null;
        }

        var trimmed = raw.Trim();
        if (trimmed.Length is < 1 or > MaxUsernameLength || trimmed.Any(char.IsControl))
        {
            return null;
        }

        return trimmed;
    }

    private static string NormalizeIp(string? remoteIp) =>
        string.IsNullOrWhiteSpace(remoteIp) ? "unknown" : remoteIp.Trim();
}
