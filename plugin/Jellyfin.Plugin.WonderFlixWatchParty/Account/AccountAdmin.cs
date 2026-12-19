using Jellyfin.Plugin.WonderFlixWatchParty.Hub;
using Jellyfin.Plugin.WonderFlixWatchParty.Protocol;
using Microsoft.Extensions.Logging;

namespace Jellyfin.Plugin.WonderFlixWatchParty.Account;

/// <summary>Gli esiti di POST Account/Admin/Test, per canale.</summary>
public static class AccountTestCodes
{
    public const string Ok = "Ok";
    public const string NotConfigured = "NotConfigured";

    /// <summary>Né il contatto dell'admin né uno scritto nella richiesta.</summary>
    public const string NoContact = "NoContact";

    /// <summary>Discord ha rifiutato token o server.</summary>
    public const string Invalid = "Invalid";

    public const string MemberNotFound = "MemberNotFound";
    public const string InvalidTarget = "InvalidTarget";
    public const string DmClosed = "DmClosed";
    public const string SendFailed = "SendFailed";
}

/// <summary>
/// Le funzioni dell'admin sul recupero (spec L §7.4): gli utenti con i loro
/// contatti (email mascherate), lo scollegamento, l'associazione diretta di un
/// contatto (senza password né codice: l'admin non è l'utente), lo stato dei
/// canali e la prova d'invio. Il codice mandato dall'admin sta in PasswordRecovery.
/// </summary>
public sealed class AccountAdmin(
    IUserDirectory users,
    ContactRegistry contacts,
    CodeBook codes,
    AccountSender sender,
    IDiscordSender discord,
    IAccountSettings settings,
    InboxService inbox,
    TimeProvider time,
    ILogger<AccountAdmin> logger,
    Invites.InviteRegistry? invites = null)
{
    /// <summary>Registro inviti iniettato da DI (per i test di registrazione).</summary>
    internal Invites.InviteRegistry? Invites => invites;

    /// <summary>Tutti gli utenti per nome, con i loro contatti.</summary>
    public List<AdminUserDto> Users()
    {
        var all = contacts.All();
        var expiries = invites?.GetAllUserExpiries();
        return users.GetUsers()
            .OrderBy(u => u.Name, StringComparer.OrdinalIgnoreCase)
            .Select(u =>
            {
                var mine = all.GetValueOrDefault(u.Id);
                var expiry = expiries is not null ? expiries.GetValueOrDefault(u.Id) : null;
                return new AdminUserDto(
                    u.Id.ToString("N"),
                    u.Name,
                    u.IsAdmin,
                    u.Enabled,
                    mine?.Discord is { } discordContact ? new AdminDiscordDto(discordContact.Name) : null,
                    mine?.Email is { } emailContact ? new AdminEmailDto(MaskEmail(emailContact.Address)) : null,
                    mine?.LastReminderAt,
                    expiry?.ExpiresAt,
                    expiry?.InviteLabel,
                    expiry?.WarningSentAt,
                    expiry?.DisabledAt is not null);
            })
            .ToList();
    }

    /// <summary>
    /// Toglie tutti i contatti di un utente e annulla i codici già mandati
    /// (di recupero e di collegamento); UnknownUser se Jellyfin non lo
    /// conosce. L'admin che l'ha fatto finisce nel registro.
    /// </summary>
    public AccountError? Unlink(Guid userId, Guid adminId)
    {
        if (users.GetUser(userId) is null)
        {
            return AccountError.UnknownUser;
        }

        contacts.RemoveAll(userId);

        // Scollegare è lo strumento per "questo contatto è compromesso": annulla anche un codice già mandato lì.
        // Un contatto compromesso non si ricollega con un codice già partito: valgono anche i codici di verifica.
        codes.Discard(userId, CodePurpose.Recovery);
        codes.Discard(userId, CodePurpose.VerifyDiscord);
        codes.Discard(userId, CodePurpose.VerifyEmail);
        logger.LogInformation(
            "Contatti di {UserId} scollegati dall'admin {AdminId}", userId.ToString("N"), AdminCaller.Describe(adminId));
        return null;
    }

    /// <summary>Cerca un membro del server Discord per nome (come "@mario"); l'admin lo vede prima di associarlo.</summary>
    public async Task<AccountResult<DiscordMember>> LookupDiscordAsync(string? name, CancellationToken cancellationToken)
    {
        if (!settings.IsDiscordConfigured())
        {
            return AccountResult<DiscordMember>.Fail(AccountError.ChannelOff);
        }

        if (ContactLinking.CleanDiscordName(name) is not { } cleaned)
        {
            return AccountResult<DiscordMember>.Fail(AccountError.InvalidTarget);
        }

        var lookup = await discord.FindMemberAsync(cleaned, cancellationToken).ConfigureAwait(false);
        if (lookup.Failed)
        {
            // Come quando si collega un contatto: una ricerca che fallisce è un errore del canale.
            sender.Record(AccountChannel.Discord, SendOutcome.Failed);
            return AccountResult<DiscordMember>.Fail(AccountError.SendFailed);
        }

        return lookup.Member is { } member
            ? AccountResult<DiscordMember>.Ok(member)
            : AccountResult<DiscordMember>.Fail(AccountError.MemberNotFound);
    }

    /// <summary>
    /// Salva il Discord di un utente, già verificato, al posto di quello che c'era. Annulla i
    /// codici di recupero e di collegamento Discord già partiti (come lo scollegamento).
    /// </summary>
    public async Task<AccountError?> SetDiscordAsync(Guid userId, string? id, string? username, Guid adminId)
    {
        if (users.GetUser(userId) is null)
        {
            return AccountError.UnknownUser;
        }

        if (!settings.IsDiscordConfigured())
        {
            return AccountError.ChannelOff;
        }

        if (!DiscordIds.IsSnowflake(id) || string.IsNullOrWhiteSpace(username))
        {
            return AccountError.InvalidTarget;
        }

        contacts.SetDiscord(userId, new DiscordContact { Id = id!, Name = username.Trim(), VerifiedAt = time.GetUtcNow() });
        await AfterSetAsync(userId, AccountChannel.Discord, CodePurpose.VerifyDiscord, adminId).ConfigureAwait(false);
        return null;
    }

    /// <summary>Come <see cref="SetDiscordAsync"/>, per l'email.</summary>
    public async Task<AccountError?> SetEmailAsync(Guid userId, string? address, Guid adminId)
    {
        if (users.GetUser(userId) is null)
        {
            return AccountError.UnknownUser;
        }

        if (!settings.IsEmailConfigured())
        {
            return AccountError.ChannelOff;
        }

        if (ContactLinking.CleanEmail(address) is not { } cleaned)
        {
            return AccountError.InvalidTarget;
        }

        contacts.SetEmail(userId, new EmailContact { Address = cleaned, VerifiedAt = time.GetUtcNow() });
        await AfterSetAsync(userId, AccountChannel.Email, CodePurpose.VerifyEmail, adminId).ConfigureAwait(false);
        return null;
    }

    /// <summary>I canali e quanti utenti attivi e non admin hanno almeno un contatto raggiungibile.</summary>
    public AccountStatusResponse Status()
    {
        var all = contacts.All();
        var eligible = users.GetUsers().Where(u => u.Enabled && !u.IsAdmin).ToList();

        // Un contatto su un canale spento non serve al recupero: non conta.
        return new AccountStatusResponse(
            Channel(AccountChannel.Discord),
            Channel(AccountChannel.Email),
            eligible.Count(u => all.TryGetValue(u.Id, out var mine) && settings.HasReachableContact(mine)),
            eligible.Count,
            settings.ContactReminderDays);
    }

    /// <summary>
    /// Un messaggio di prova per canale: al nome Discord e all'indirizzo
    /// scritti, oppure ai contatti dell'admin. Discord controlla prima token
    /// e server.
    /// </summary>
    public async Task<AccountTestResponse> TestAsync(
        Guid adminId, string? language, string? discordName, string? email, CancellationToken cancellationToken)
    {
        var mine = contacts.Get(adminId);
        var message = AccountMessages.Test(language);

        // In parallelo: l'attesa è quella del canale più lento, non la somma (l'app aspetta al massimo 30 s).
        var discordTest = TestDiscordAsync(mine, discordName, message, cancellationToken);
        var emailTest = TestEmailAsync(mine, email, message, cancellationToken);
        await Task.WhenAll(discordTest, emailTest).ConfigureAwait(false);
        return new AccountTestResponse(await discordTest.ConfigureAwait(false), await emailTest.ConfigureAwait(false));
    }

    /// <summary>"m•••@example.com": prima lettera, puntini, dominio intero.</summary>
    internal static string MaskEmail(string address)
    {
        var at = address.LastIndexOf('@');
        return at <= 0 ? "•••" : address[..1] + "•••" + address[at..];
    }

    private async Task<string> TestDiscordAsync(
        UserContacts mine, string? name, AccountMessage message, CancellationToken cancellationToken)
    {
        if (!settings.IsDiscordConfigured())
        {
            return AccountTestCodes.NotConfigured;
        }

        var check = await discord.CheckAsync(cancellationToken).ConfigureAwait(false);
        if (check == DiscordCheck.Invalid)
        {
            sender.RecordInvalid(AccountChannel.Discord);
            return AccountTestCodes.Invalid;
        }

        if (check == DiscordCheck.Failed)
        {
            sender.Record(AccountChannel.Discord, SendOutcome.Failed);
            return AccountTestCodes.SendFailed;
        }

        var target = mine.Discord?.Id;
        if (!string.IsNullOrWhiteSpace(name))
        {
            // Un nome scritto male non è un nome Discord: come l'email non valida, è un obiettivo non valido.
            var cleaned = ContactLinking.CleanDiscordName(name);
            if (cleaned is null)
            {
                return AccountTestCodes.InvalidTarget;
            }

            var lookup = await discord.FindMemberAsync(cleaned, cancellationToken).ConfigureAwait(false);
            if (lookup.Failed)
            {
                // Come quando si collega un contatto: una ricerca che fallisce è un errore del canale.
                sender.Record(AccountChannel.Discord, SendOutcome.Failed);
                return AccountTestCodes.SendFailed;
            }

            if (lookup.Member is null)
            {
                return AccountTestCodes.MemberNotFound;
            }

            target = lookup.Member.Id;
        }

        return target is null
            ? AccountTestCodes.NoContact
            : Outcome(await sender.SendAsync(AccountChannel.Discord, target, message, cancellationToken).ConfigureAwait(false));
    }

    private async Task<string> TestEmailAsync(
        UserContacts mine, string? email, AccountMessage message, CancellationToken cancellationToken)
    {
        if (!settings.IsEmailConfigured())
        {
            return AccountTestCodes.NotConfigured;
        }

        var target = mine.Email?.Address;
        if (!string.IsNullOrWhiteSpace(email))
        {
            target = ContactLinking.CleanEmail(email);
            if (target is null)
            {
                return AccountTestCodes.InvalidTarget;
            }
        }

        return target is null
            ? AccountTestCodes.NoContact
            : Outcome(await sender.SendAsync(AccountChannel.Email, target, message, cancellationToken).ConfigureAwait(false));
    }

    // Il contatto è cambiato: i codici già partiti (al contatto di prima) non valgono più e i promemoria spariscono.
    private async Task AfterSetAsync(Guid userId, AccountChannel channel, CodePurpose verify, Guid adminId)
    {
        codes.Discard(userId, CodePurpose.Recovery);
        codes.Discard(userId, verify);
        await inbox.RemoveContactRemindersAsync(userId).ConfigureAwait(false);
        logger.LogInformation(
            "{Channel} di {UserId} associato dall'admin {AdminId}", channel, userId.ToString("N"), AdminCaller.Describe(adminId));
    }

    private static string Outcome(SendOutcome outcome) => outcome switch
    {
        SendOutcome.Sent => AccountTestCodes.Ok,
        SendOutcome.DmClosed => AccountTestCodes.DmClosed,
        _ => AccountTestCodes.SendFailed,
    };

    // Di un canale spento non si mostra l'ultimo errore: è di quando era acceso.
    private ChannelStatusDto Channel(AccountChannel channel)
    {
        var configured = settings.IsConfigured(channel);
        return new ChannelStatusDto(
            configured,
            configured && sender.LastError(channel) is { } error ? new SendErrorDto(error.At, error.Code) : null);
    }
}
