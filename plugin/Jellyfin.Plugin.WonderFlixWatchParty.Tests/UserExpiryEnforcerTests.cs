using Jellyfin.Plugin.WonderFlixWatchParty.Account;
using Jellyfin.Plugin.WonderFlixWatchParty.Hub;
using Jellyfin.Plugin.WonderFlixWatchParty.Invites;
using Jellyfin.Plugin.WonderFlixWatchParty.Protocol;
using Microsoft.Extensions.Logging.Abstractions;
using Microsoft.Extensions.Time.Testing;
using Xunit;

namespace Jellyfin.Plugin.WonderFlixWatchParty.Tests;

public sealed class UserExpiryEnforcerTests : IDisposable
{
    private static readonly CancellationToken Ct = CancellationToken.None;

    private readonly TempFolder _folder = new();
    private readonly FakeTimeProvider _time = new(new DateTimeOffset(2026, 12, 19, 12, 0, 0, TimeSpan.Zero));
    private readonly FakeServer _server = new();
    private readonly InviteServiceTests.FakeInviteSettings _settings = new();
    private readonly FakeAccountSettings _accountSettings = new();
    private readonly FakeDiscordSender _discord = new();
    private readonly FakeMailSender _mail = new();
    private readonly InviteServiceTests.FakeUserProvisioner _provisioner;
    private readonly ContactRegistry _contacts;
    private readonly InviteRegistry _registry;
    private readonly InboxService _inbox;
    private readonly AdminAlerts _alerts;
    private readonly AccountSender _sender;
    private readonly UserExpiryEnforcer _enforcer;
    private readonly UserRef _admin;

    public UserExpiryEnforcerTests()
    {
        _provisioner = new InviteServiceTests.FakeUserProvisioner(_server);
        _contacts = TestAccount.Registry(_folder);
        _registry = new InviteRegistry(
            new InviteStore(_folder.InvitesFile, NullLogger<InviteStore>.Instance),
            NullLogger<InviteRegistry>.Instance);
        _inbox = TestInbox.Create(_server, _folder, _time);
        _alerts = new AdminAlerts(_inbox, _server, _time, NullLogger<AdminAlerts>.Instance);
        _sender = new AccountSender(_discord, _mail, _accountSettings, _time);
        _admin = _server.AddUser("Admin", isAdmin: true);
        _enforcer = new UserExpiryEnforcer(
            _registry,
            _settings,
            _provisioner,
            _server,
            _contacts,
            _sender,
            _time,
            NullLogger<UserExpiryEnforcer>.Instance,
            _alerts);
    }

    public void Dispose() => _folder.Dispose();

    [Fact]
    public async Task PruneGuardKeepsRecordsWhenUserDirectoryIsEmptyAndPrunesWhenNonEmpty()
    {
        var ghostId = Guid.NewGuid();
        _registry.SetUserExpiry(ghostId, _time.GetUtcNow().AddDays(5), clearDisabledAt: false);
        _server.Users.Clear();

        await _enforcer.RunAsync(Ct);
        Assert.NotNull(_registry.GetUserExpiry(ghostId));

        _server.AddUser("Admin", isAdmin: true);
        await _enforcer.RunAsync(Ct);
        Assert.Null(_registry.GetUserExpiry(ghostId));
    }

    [Fact]
    public async Task AdminsAreNeverWarnedOrDisabled()
    {
        _registry.SetUserExpiry(_admin.Id, _time.GetUtcNow().AddHours(-1), clearDisabledAt: false);
        _contacts.SetEmail(_admin.Id, new EmailContact { Address = "admin@example.com", VerifiedAt = _time.GetUtcNow() });

        await _enforcer.RunAsync(Ct);

        Assert.True(_server.GetUser(_admin.Id)!.Enabled);
        Assert.Empty(_provisioner.EnabledCalls);
        Assert.Empty(_mail.Sent);
        Assert.Empty(_inbox.Get(_admin.Id).Entries);
    }

    [Fact]
    public async Task ExpiryTakesPrecedenceOverWarningAndDisablesAndNotifiesOnce()
    {
        var mario = AddUserWithEmail("Mario", "mario@example.com");
        _registry.SetUserExpiry(mario.Id, _time.GetUtcNow(), clearDisabledAt: false, language: "en");

        await _enforcer.RunAsync(Ct);
        await _enforcer.RunAsync(Ct);

        Assert.False(_server.GetUser(mario.Id)!.Enabled);
        Assert.Single(_provisioner.EnabledCalls);
        var email = Assert.Single(_mail.Sent);
        Assert.Contains("expired", email.Message.Subject, StringComparison.OrdinalIgnoreCase);

        var adminEntries = _inbox.Get(_admin.Id).Entries;
        Assert.Single(adminEntries);
        Assert.Equal(InboxEntryTypes.AccountExpired, adminEntries[0].Type);
        Assert.Equal("Mario", adminEntries[0].UserName);
    }

    [Fact]
    public async Task AlreadyDisabledUserIsMarkedExpiredWithoutCallingDisable()
    {
        var mario = AddUserWithEmail("Mario", "mario@example.com", enabled: false);
        _registry.SetUserExpiry(mario.Id, _time.GetUtcNow().AddMinutes(-5), clearDisabledAt: false, language: "it");

        await _enforcer.RunAsync(Ct);

        Assert.Empty(_provisioner.EnabledCalls);
        Assert.NotNull(_registry.GetUserExpiry(mario.Id)!.DisabledAt);
        Assert.Single(_mail.Sent);
        Assert.Single(_inbox.Get(_admin.Id).Entries, e => e.Type == InboxEntryTypes.AccountExpired);
    }

    [Fact]
    public async Task WarningNotSentWhenDisabledOrOutsideWindow()
    {
        var mario = AddUserWithEmail("Mario", "mario@example.com");
        _settings.ExpiryWarningHours = 0;
        _registry.SetUserExpiry(mario.Id, _time.GetUtcNow().AddHours(1), clearDisabledAt: false);

        await _enforcer.RunAsync(Ct);
        Assert.Empty(_mail.Sent);
        Assert.Empty(_inbox.Get(_admin.Id).Entries);

        _settings.ExpiryWarningHours = 24;
        _registry.SetUserExpiry(mario.Id, _time.GetUtcNow().AddHours(25), clearDisabledAt: false);

        await _enforcer.RunAsync(Ct);
        Assert.Empty(_mail.Sent);
        Assert.Empty(_inbox.Get(_admin.Id).Entries);
    }

    [Fact]
    public async Task AdminWarningAlertFiresOnceEvenWithNoContacts()
    {
        var mario = _server.AddUser("Mario");
        _registry.SetUserExpiry(mario.Id, _time.GetUtcNow().AddHours(12), clearDisabledAt: false);

        await _enforcer.RunAsync(Ct);
        await _enforcer.RunAsync(Ct);

        var expiry = _registry.GetUserExpiry(mario.Id)!;
        Assert.NotNull(expiry.AdminWarningSentAt);
        Assert.Null(expiry.WarningSentAt);

        var entry = Assert.Single(_inbox.Get(_admin.Id).Entries);
        Assert.Equal(InboxEntryTypes.AccountExpiring, entry.Type);
        Assert.Equal("Mario", entry.UserName);
    }

    [Fact]
    public async Task AdminWarningFiresOnceEvenWhenUserSendFailsAndUserRetriesAfterCooldown()
    {
        var mario = AddUserWithEmail("Mario", "mario@example.com");
        _registry.SetUserExpiry(mario.Id, _time.GetUtcNow().AddHours(12), clearDisabledAt: false, language: "en");
        _mail.Outcomes["mario@example.com"] = SendOutcome.Failed;

        // Primo giro: admin alert parte e si segna; invio email fallisce -> cooldown di 1 ora.
        await _enforcer.RunAsync(Ct);
        Assert.Single(_inbox.Get(_admin.Id).Entries, e => e.Type == InboxEntryTypes.AccountExpiring);
        Assert.NotNull(_registry.GetUserExpiry(mario.Id)!.AdminWarningSentAt);
        Assert.Null(_registry.GetUserExpiry(mario.Id)!.WarningSentAt);

        // Entro 1 ora: nessun nuovo avviso admin né retry email.
        _mail.Outcomes["mario@example.com"] = SendOutcome.Sent;
        _time.Advance(TimeSpan.FromMinutes(30));
        await _enforcer.RunAsync(Ct);
        Assert.Empty(_mail.Sent);
        Assert.Single(_inbox.Get(_admin.Id).Entries);

        // Dopo 1 ora: retry email riesce e segna WarningSentAt.
        _time.Advance(TimeSpan.FromMinutes(31));
        await _enforcer.RunAsync(Ct);
        var sent = Assert.Single(_mail.Sent);
        Assert.Contains("expiring", sent.Message.Subject, StringComparison.OrdinalIgnoreCase);
        Assert.NotNull(_registry.GetUserExpiry(mario.Id)!.WarningSentAt);
        Assert.Single(_inbox.Get(_admin.Id).Entries);
    }

    [Fact]
    public async Task ExtendingExpiryResetsBothWarningFlagsAndAlertsAgainInWindow()
    {
        var mario = AddUserWithEmail("Mario", "mario@example.com");
        _registry.SetUserExpiry(mario.Id, _time.GetUtcNow().AddHours(12), clearDisabledAt: false);

        await _enforcer.RunAsync(Ct);
        Assert.Single(_mail.Sent);
        Assert.Single(_inbox.Get(_admin.Id).Entries);

        _registry.SetUserExpiry(mario.Id, _time.GetUtcNow().AddHours(18), clearDisabledAt: false);
        var reset = _registry.GetUserExpiry(mario.Id)!;
        Assert.Null(reset.WarningSentAt);
        Assert.Null(reset.AdminWarningSentAt);

        await _enforcer.RunAsync(Ct);
        Assert.Equal(2, _mail.Sent.Count);
        Assert.Equal(2, _inbox.Get(_admin.Id).Entries.Count);
    }

    [Fact]
    public async Task ConcurrentExtensionDuringDisableSkipsExpiredNotifications()
    {
        var mario = AddUserWithEmail("Mario", "mario@example.com");
        _registry.SetUserExpiry(mario.Id, _time.GetUtcNow().AddMinutes(-1), clearDisabledAt: false);
        _provisioner.OnSetEnabledAsync = (_, _, _) =>
        {
            _registry.SetUserExpiry(mario.Id, _time.GetUtcNow().AddDays(30), clearDisabledAt: true);
            return Task.FromResult<bool?>(true);
        };

        await _enforcer.RunAsync(Ct);

        Assert.Empty(_mail.Sent);
        Assert.Empty(_inbox.Get(_admin.Id).Entries);
        Assert.Null(_registry.GetUserExpiry(mario.Id)!.DisabledAt);
    }

    [Fact]
    public async Task SenderExceptionDuringWarningIsCaughtAndRespectsRetryCooldown()
    {
        var mario = AddUserWithEmail("Mario", "mario@example.com");
        var luigi = AddUserWithEmail("Luigi", "luigi@example.com");
        _registry.SetUserExpiry(mario.Id, _time.GetUtcNow().AddHours(6), clearDisabledAt: false);
        _registry.SetUserExpiry(luigi.Id, _time.GetUtcNow().AddHours(6), clearDisabledAt: false);

        var throwingMail = new ThrowingMailSender("mario@example.com");
        var enforcer = new UserExpiryEnforcer(
            _registry,
            _settings,
            _provisioner,
            _server,
            _contacts,
            new AccountSender(_discord, throwingMail, _accountSettings, _time),
            _time,
            NullLogger<UserExpiryEnforcer>.Instance,
            _alerts);

        await enforcer.RunAsync(Ct);
        Assert.Equal(1, throwingMail.Attempts);
        Assert.Null(_registry.GetUserExpiry(mario.Id)!.WarningSentAt);
        Assert.NotNull(_registry.GetUserExpiry(luigi.Id)!.WarningSentAt);

        _time.Advance(TimeSpan.FromMinutes(30));
        await enforcer.RunAsync(Ct);
        Assert.Equal(1, throwingMail.Attempts);

        throwingMail.ThrowFor = null;
        _time.Advance(TimeSpan.FromMinutes(31));
        await enforcer.RunAsync(Ct);
        Assert.Equal(2, throwingMail.Attempts);
        Assert.NotNull(_registry.GetUserExpiry(mario.Id)!.WarningSentAt);
    }

    [Fact]
    public async Task ConcurrentExtensionDuringWarningSendDoesNotMarkNewExpiryAsWarned()
    {
        var mario = AddUserWithEmail("Mario", "mario@example.com");
        _registry.SetUserExpiry(mario.Id, _time.GetUtcNow().AddHours(6), clearDisabledAt: false);
        var extendingMail = new CallbackMailSender(() =>
            _registry.SetUserExpiry(mario.Id, _time.GetUtcNow().AddDays(30), clearDisabledAt: false));
        var enforcer = new UserExpiryEnforcer(
            _registry,
            _settings,
            _provisioner,
            _server,
            _contacts,
            new AccountSender(_discord, extendingMail, _accountSettings, _time),
            _time,
            NullLogger<UserExpiryEnforcer>.Instance,
            _alerts);

        await enforcer.RunAsync(Ct);

        Assert.Null(_registry.GetUserExpiry(mario.Id)!.WarningSentAt);
    }

    private sealed class ThrowingMailSender(string throwFor) : IMailSender
    {
        public string? ThrowFor { get; set; } = throwFor;

        public int Attempts { get; private set; }

        public Task<SendOutcome> SendAsync(string to, AccountMessage message, CancellationToken cancellationToken)
        {
            if (string.Equals(to, "mario@example.com", StringComparison.OrdinalIgnoreCase))
            {
                Attempts++;
            }

            if (string.Equals(to, ThrowFor, StringComparison.OrdinalIgnoreCase))
            {
                throw new InvalidOperationException("smtp esploso");
            }

            return Task.FromResult(SendOutcome.Sent);
        }
    }

    private sealed class CallbackMailSender(Action onSend) : IMailSender
    {
        public Task<SendOutcome> SendAsync(string to, AccountMessage message, CancellationToken cancellationToken)
        {
            onSend();
            return Task.FromResult(SendOutcome.Sent);
        }
    }

    private UserRef AddUserWithEmail(string name, string email, bool enabled = true)
    {
        var user = _server.AddUser(name, enabled: enabled);
        _contacts.SetEmail(user.Id, new EmailContact { Address = email, VerifiedAt = _time.GetUtcNow() });
        return user;
    }
}
