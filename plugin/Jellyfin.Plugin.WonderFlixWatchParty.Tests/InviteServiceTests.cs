using Jellyfin.Plugin.WonderFlixWatchParty.Account;
using Jellyfin.Plugin.WonderFlixWatchParty.Hub;
using Jellyfin.Plugin.WonderFlixWatchParty.Invites;
using Jellyfin.Plugin.WonderFlixWatchParty.Protocol;
using Microsoft.Extensions.Logging.Abstractions;
using Microsoft.Extensions.Time.Testing;
using Xunit;

namespace Jellyfin.Plugin.WonderFlixWatchParty.Tests;

public sealed class InviteServiceTests : IDisposable
{
    private static readonly CancellationToken Ct = CancellationToken.None;
    private static readonly Guid AdminId = Guid.NewGuid();
    private const string DefaultIp = "203.0.113.10";

    private readonly TempFolder _folder = new();
    private readonly FakeTimeProvider _time = new(new DateTimeOffset(2026, 12, 19, 12, 0, 0, TimeSpan.Zero));
    private readonly FakeServer _server = new();
    private readonly FakeInviteSettings _settings = new();
    private readonly FakeAccountSettings _accountSettings = new();
    private readonly FakeDiscordSender _discord = new();
    private readonly FakeUserProvisioner _provisioner;
    private readonly ContactRegistry _contacts;
    private readonly InviteRegistry _registry;
    private readonly InboxService _inbox;
    private readonly AdminAlerts _alerts;
    private readonly RateLimiter _limiter;
    private readonly RecordingLogger<InviteService> _logger = new();
    private readonly InviteService _service;
    private readonly UserRef _template;
    private readonly UserRef _admin;

    public InviteServiceTests()
    {
        _provisioner = new FakeUserProvisioner(_server);
        _contacts = TestAccount.Registry(_folder);
        _registry = new InviteRegistry(
            new InviteStore(_folder.InvitesFile, NullLogger<InviteStore>.Instance),
            NullLogger<InviteRegistry>.Instance);
        _inbox = TestInbox.Create(_server, _folder, _time);
        _alerts = new AdminAlerts(_inbox, _server, _time, NullLogger<AdminAlerts>.Instance);
        _limiter = new RateLimiter(_time);
        _admin = _server.AddUser("Admin", isAdmin: true);
        _template = _server.AddUser("Template");
        _settings.DefaultTemplateUserId = _template.Id;
        _service = new InviteService(
            _registry,
            _settings,
            _provisioner,
            _server,
            _contacts,
            _discord,
            _accountSettings,
            _limiter,
            _time,
            _logger,
            _alerts);
    }

    public void Dispose() => _folder.Dispose();

    [Fact]
    public void GetPublicReturnsPublicFieldsOnly()
    {
        var linkExpires = _time.GetUtcNow().AddDays(7);
        var invite = CreateRecord("marco-trial", label: "Segreto admin", expiresAt: linkExpires, userDurationMinutes: 1440);
        Assert.Equal(InviteRegistryStatus.Ok, _registry.CreateInvite(invite));

        var result = _service.GetPublic(" marco-trial ", DefaultIp);

        Assert.Null(result.Error);
        Assert.Equal(
            new PublicInviteDto(
                "marco-trial",
                linkExpires,
                1440,
                new AccountChannelsDto(true, true),
                PasswordRecovery.MinPasswordLength),
            result.Value);
    }

    [Fact]
    public void GetPublicMapsInvalidRevokedExpiredExhaustedAndTemplateMissing()
    {
        Assert.Equal(InviteError.InvalidInvite, _service.GetPublic("!", DefaultIp).Error);
        Assert.Equal(InviteError.InvalidInvite, _service.GetPublic("missing-code", DefaultIp).Error);

        _registry.CreateInvite(CreateRecord("revoked-one", revoked: true));
        Assert.Equal(InviteError.InviteRevoked, _service.GetPublic("revoked-one", DefaultIp).Error);

        _registry.CreateInvite(CreateRecord("expired-one", expiresAt: _time.GetUtcNow()));
        Assert.Equal(InviteError.InviteExpired, _service.GetPublic("expired-one", DefaultIp).Error);

        _registry.CreateInvite(CreateRecord("used-one", maxUses: 1, uses: 1));
        Assert.Equal(InviteError.InviteExhausted, _service.GetPublic("used-one", DefaultIp).Error);

        _registry.CreateInvite(CreateRecord("in-flight-one", maxUses: 1));
        Assert.True(_registry.TryReserveRedemption("in-flight-one", "primo", _template.Id, _time.GetUtcNow(), out var res, out _));
        Assert.Equal(InviteError.InviteExhausted, _service.GetPublic("in-flight-one", DefaultIp).Error);
        _registry.ReleaseReservation(res!);
        Assert.Null(_service.GetPublic("in-flight-one", DefaultIp).Error);

        _registry.CreateInvite(CreateRecord("bad-template", templateUserId: Guid.NewGuid()));
        Assert.Equal(InviteError.TemplateMissing, _service.GetPublic("bad-template", DefaultIp).Error);
    }

    [Fact]
    public void GetPublicRejectsInvalidDefaultTemplateOnlyWhenInviteHasNoOverride()
    {
        _settings.DefaultTemplateUserId = null;
        _settings.HasInvalidDefaultTemplate = true;

        _registry.CreateInvite(CreateRecord("inherits-default"));
        _registry.CreateInvite(CreateRecord("has-override", templateUserId: _template.Id));

        Assert.Equal(InviteError.TemplateMissing, _service.GetPublic("inherits-default", DefaultIp).Error);
        Assert.Null(_service.GetPublic("has-override", DefaultIp).Error);
    }

    [Fact]
    public void GetPublicIpLimitDoesNotConsumeGlobalBucket()
    {
        _registry.CreateInvite(CreateRecord("valid-code"));

        for (var i = 0; i < 30; i++)
        {
            Assert.Null(_service.GetPublic("valid-code", "198.51.100.1").Error);
        }

        // Altro IP può ancora accedere; l'IP bloccato non consuma il bucket globale.
        for (var i = 0; i < 10; i++)
        {
            Assert.Equal(InviteError.RateLimited, _service.GetPublic("valid-code", "198.51.100.1").Error);
        }

        Assert.Null(_service.GetPublic("valid-code", "198.51.100.2").Error);
    }

    [Fact]
    public void GetPublicGlobalLimitAppliesAcrossIps()
    {
        _registry.CreateInvite(CreateRecord("valid-code"));

        for (var i = 0; i < 120; i++)
        {
            Assert.Null(_service.GetPublic("valid-code", $"198.51.100.{i}").Error);
        }

        Assert.Equal(InviteError.RateLimited, _service.GetPublic("valid-code", "203.0.113.250").Error);
    }

    [Fact]
    public async Task RedeemCreatesUserSavesContactsRaisesAlertAndLogsUserIdOnly()
    {
        _discord.Members["mario"] = new DiscordMember("222222222222222222", "mario");
        _registry.CreateInvite(CreateRecord("welcome-2026", label: "Amici calcio", userDurationMinutes: 60));

        var result = await _service.RedeemAsync(
            "welcome-2026",
            new RedeemInviteRequest
            {
                Username = "  Mario  ",
                Password = "super-secret-password",
                Email = "mario@example.com",
                Discord = "@Mario",
                Language = "en",
            },
            DefaultIp,
            Ct);

        Assert.Null(result.Error);
        var created = _provisioner.LastCreated!;
        Assert.Equal("Mario", created.Username);
        Assert.Equal("super-secret-password", created.Password);
        Assert.Equal(_template.Id, created.TemplateUserId);
        Assert.Equal(CancellationToken.None, created.Token);

        var expectedExpiresAt = _time.GetUtcNow().AddMinutes(60);
        Assert.Equal(new RedeemInviteResponse(created.UserId.ToString("N"), "Mario", expectedExpiresAt), result.Value);

        var expiry = _registry.GetUserExpiry(created.UserId)!;
        Assert.Equal(expectedExpiresAt, expiry.ExpiresAt);
        Assert.Equal("Amici calcio", expiry.InviteLabel);
        Assert.Equal("en", expiry.Language);

        var savedContacts = _contacts.Get(created.UserId);
        Assert.Equal("mario@example.com", savedContacts.Email!.Address);
        Assert.Equal(_time.GetUtcNow(), savedContacts.Email.VerifiedAt);
        Assert.Equal("222222222222222222", savedContacts.Discord!.Id);
        Assert.Equal("mario", savedContacts.Discord.Name);
        Assert.Equal(_time.GetUtcNow(), savedContacts.Discord.VerifiedAt);

        var logEntry = Assert.Single(_logger.Entries);
        Assert.Contains(created.UserId.ToString("N"), logEntry.Message, StringComparison.Ordinal);
        Assert.DoesNotContain("super-secret-password", logEntry.Message, StringComparison.Ordinal);
        Assert.DoesNotContain("mario@example.com", logEntry.Message, StringComparison.Ordinal);
        Assert.DoesNotContain("Mario", logEntry.Message, StringComparison.Ordinal);

        await WaitForAlertAsync(_admin.Id, InboxEntryTypes.InviteUsed);
        var entry = Assert.Single(_inbox.Get(_admin.Id).Entries);
        Assert.Equal(InboxEntryTypes.InviteUsed, entry.Type);
        Assert.Equal("Amici calcio", entry.Title);
        Assert.Equal("Mario", entry.UserName);
    }

    [Fact]
    public async Task RedeemWithoutDurationCreatesPermanentUserAndDefaultsLanguageToItalian()
    {
        _registry.CreateInvite(CreateRecord("perm-invite"));

        var result = await _service.RedeemAsync(
            "perm-invite",
            new RedeemInviteRequest { Username = "Luigi", Password = "password123" },
            DefaultIp,
            Ct);

        Assert.Null(result.Error);
        Assert.Null(result.Value!.ExpiresAt);
        Assert.Null(_registry.GetUserExpiry(Guid.ParseExact(result.Value.UserId, "N")));
    }

    [Fact]
    public async Task RedeemChecksInviteStatusBeforeUsernameTaken()
    {
        _server.AddUser("Mario");
        _registry.CreateInvite(CreateRecord("revoked-one", revoked: true));
        _registry.CreateInvite(CreateRecord("expired-one", expiresAt: _time.GetUtcNow()));
        _registry.CreateInvite(CreateRecord("used-one", maxUses: 1, uses: 1));

        var req = new RedeemInviteRequest { Username = "Mario", Password = "password123" };
        Assert.Equal(InviteError.InviteRevoked, (await _service.RedeemAsync("revoked-one", req, DefaultIp, Ct)).Error);
        Assert.Equal(InviteError.InviteExpired, (await _service.RedeemAsync("expired-one", req, DefaultIp, Ct)).Error);
        Assert.Equal(InviteError.InviteExhausted, (await _service.RedeemAsync("used-one", req, DefaultIp, Ct)).Error);
    }

    [Fact]
    public async Task RedeemValidatesFieldsBeforeDiscordLookup()
    {
        _server.AddUser("TakenUser");
        _registry.CreateInvite(CreateRecord("active-code"));
        _registry.CreateInvite(CreateRecord("missing-template", templateUserId: Guid.NewGuid()));

        Assert.Equal(InviteError.InvalidInvite, (await _service.RedeemAsync("active-code", null, DefaultIp, Ct)).Error);
        Assert.Equal(InviteError.InvalidInvite, (await _service.RedeemAsync("!", new RedeemInviteRequest { Username = "a", Password = "password123" }, DefaultIp, Ct)).Error);
        Assert.Equal(InviteError.InvalidUsername, (await _service.RedeemAsync("active-code", new RedeemInviteRequest { Username = "   ", Password = "password123" }, DefaultIp, Ct)).Error);
        Assert.Equal(InviteError.InvalidUsername, (await _service.RedeemAsync("active-code", new RedeemInviteRequest { Username = new string('a', 65), Password = "password123" }, DefaultIp, Ct)).Error);
        Assert.Equal(InviteError.InvalidUsername, (await _service.RedeemAsync("active-code", new RedeemInviteRequest { Username = "bad\nname", Password = "password123" }, DefaultIp, Ct)).Error);
        Assert.Equal(InviteError.WeakPassword, (await _service.RedeemAsync("active-code", new RedeemInviteRequest { Username = "Luigi", Password = "12345" }, DefaultIp, Ct)).Error);
        Assert.Equal(InviteError.WeakPassword, (await _service.RedeemAsync("active-code", new RedeemInviteRequest { Username = "Luigi", Password = new string('x', 1025) }, DefaultIp, Ct)).Error);
        Assert.Equal(InviteError.InvalidEmail, (await _service.RedeemAsync("active-code", new RedeemInviteRequest { Username = "Luigi", Password = "password123", Email = "not-an-email" }, DefaultIp, Ct)).Error);
        Assert.Equal(InviteError.InvalidDiscord, (await _service.RedeemAsync("active-code", new RedeemInviteRequest { Username = "Luigi", Password = "password123", Discord = "x" }, DefaultIp, Ct)).Error);
        Assert.Equal(InviteError.UsernameTaken, (await _service.RedeemAsync("active-code", new RedeemInviteRequest { Username = "TakenUser", Password = "password123", Discord = "mario" }, DefaultIp, Ct)).Error);
        Assert.Equal(InviteError.TemplateMissing, (await _service.RedeemAsync("missing-template", new RedeemInviteRequest { Username = "Luigi", Password = "password123", Discord = "mario" }, "198.51.100.5", Ct)).Error);

        Assert.Empty(_discord.Searches);
    }

    [Fact]
    public async Task RedeemRejectsOptionalContactWhenChannelIsOff()
    {
        _registry.CreateInvite(CreateRecord("active-code"));
        _accountSettings.SmtpHost = string.Empty;
        Assert.Equal(
            InviteError.ChannelOff,
            (await _service.RedeemAsync("active-code", new RedeemInviteRequest { Username = "Luigi", Password = "password123", Email = "luigi@example.com" }, DefaultIp, Ct)).Error);

        _accountSettings.SmtpHost = "smtp.example.com";
        _accountSettings.DiscordBotToken = string.Empty;
        Assert.Equal(
            InviteError.ChannelOff,
            (await _service.RedeemAsync("active-code", new RedeemInviteRequest { Username = "Luigi", Password = "password123", Discord = "luigi" }, DefaultIp, Ct)).Error);
    }

    [Fact]
    public async Task RedeemHandlesDiscordLookupFailures()
    {
        _registry.CreateInvite(CreateRecord("active-code"));

        Assert.Equal(
            InviteError.MemberNotFound,
            (await _service.RedeemAsync("active-code", new RedeemInviteRequest { Username = "Luigi", Password = "password123", Discord = "ghost" }, DefaultIp, Ct)).Error);

        _discord.SearchFails = true;
        Assert.Equal(
            InviteError.SendFailed,
            (await _service.RedeemAsync("active-code", new RedeemInviteRequest { Username = "Luigi", Password = "password123", Discord = "mario" }, DefaultIp, Ct)).Error);

        _discord.SearchFails = false;
        _discord.Members["weird"] = new DiscordMember("not-a-snowflake", "weird");
        Assert.Equal(
            InviteError.SendFailed,
            (await _service.RedeemAsync("active-code", new RedeemInviteRequest { Username = "Luigi", Password = "password123", Discord = "weird" }, DefaultIp, Ct)).Error);

        Assert.Empty(_provisioner.Created);
    }

    [Fact]
    public async Task RedeemRateLimitsIpAndGlobalBucketsProperly()
    {
        _registry.CreateInvite(CreateRecord("active-code"));

        // 10 tentativi IP esauriscono sia InviteRedeemIp sia InviteRedeemFail senza consumare tutto il globale.
        for (var i = 0; i < 10; i++)
        {
            Assert.Equal(
                InviteError.InvalidInvite,
                (await _service.RedeemAsync("nope", new RedeemInviteRequest { Username = $"u{i}", Password = "password123" }, "198.51.100.1", Ct)).Error);
        }

        Assert.Equal(
            InviteError.RateLimited,
            (await _service.RedeemAsync("active-code", new RedeemInviteRequest { Username = "blocked", Password = "password123" }, "198.51.100.1", Ct)).Error);

        // Un altro IP può ancora riscattare fino a raggiungere il tetto globale (30).
        for (var i = 0; i < 20; i++)
        {
            Assert.Null(
                (await _service.RedeemAsync("active-code", new RedeemInviteRequest { Username = $"ok{i}", Password = "password123" }, $"198.51.100.{i + 10}", Ct)).Error);
        }

        Assert.Equal(
            InviteError.RateLimited,
            (await _service.RedeemAsync("active-code", new RedeemInviteRequest { Username = "over-global", Password = "password123" }, "203.0.113.99", Ct)).Error);
    }

    [Fact]
    public async Task RedeemRunsCreateUserUncancelled()
    {
        _registry.CreateInvite(CreateRecord("uncancel-code", userDurationMinutes: 30));
        using var cts = new CancellationTokenSource();
        cts.Cancel();

        var result = await _service.RedeemAsync(
            "uncancel-code",
            new RedeemInviteRequest { Username = "Persistent", Password = "password123" },
            DefaultIp,
            cts.Token);

        Assert.Null(result.Error);
        Assert.Equal(CancellationToken.None, _provisioner.LastCreated!.Token);
        Assert.Equal(1, _registry.GetInviteByCode("uncancel-code")!.Uses);
    }

    [Fact]
    public async Task ConcurrentSingleUseRedeemAllowsExactlyOneWinner()
    {
        _registry.CreateInvite(CreateRecord("single-use", maxUses: 1));
        var entered = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
        var release = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
        _provisioner.OnCreateAsync = async (_, _, _, _) =>
        {
            entered.TrySetResult();
            await release.Task;
            return null;
        };

        var first = _service.RedeemAsync("single-use", new RedeemInviteRequest { Username = "First", Password = "password123" }, "198.51.100.1", Ct);
        await entered.Task;

        var second = await _service.RedeemAsync("single-use", new RedeemInviteRequest { Username = "Second", Password = "password123" }, "198.51.100.2", Ct);
        release.SetResult();
        var firstResult = await first;

        Assert.Null(firstResult.Error);
        Assert.Equal(InviteError.InviteExhausted, second.Error);
        Assert.Single(_provisioner.Created);
        Assert.Equal(1, _registry.GetInviteByCode("single-use")!.Uses);
    }

    [Fact]
    public async Task ConcurrentDuplicateUsernameAllowsOnlyOneWinner()
    {
        _registry.CreateInvite(CreateRecord("multi-use"));
        var entered = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
        var release = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
        _provisioner.OnCreateAsync = async (_, _, _, _) =>
        {
            entered.TrySetResult();
            await release.Task;
            return null;
        };

        var first = _service.RedeemAsync("multi-use", new RedeemInviteRequest { Username = "Mario", Password = "password123" }, "198.51.100.1", Ct);
        await entered.Task;

        var second = await _service.RedeemAsync("multi-use", new RedeemInviteRequest { Username = "mario", Password = "password123" }, "198.51.100.2", Ct);
        release.SetResult();
        var firstResult = await first;

        Assert.Null(firstResult.Error);
        Assert.Equal(InviteError.UsernameTaken, second.Error);
    }

    [Fact]
    public async Task MidFlightDeleteStillCommitsUserExpiryAndReleasesPendingUsername()
    {
        var invite = CreateRecord("delete-me", label: "Temp link", userDurationMinutes: 120);
        _registry.CreateInvite(invite);
        var entered = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
        var release = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
        _provisioner.OnCreateAsync = async (_, _, _, _) =>
        {
            entered.TrySetResult();
            await release.Task;
            return null;
        };

        var redeemTask = _service.RedeemAsync("delete-me", new RedeemInviteRequest { Username = "Ghost", Password = "password123" }, DefaultIp, Ct);
        await entered.Task;

        Assert.Null(_service.Delete(invite.Id, AdminId));
        release.SetResult();

        var result = await redeemTask;
        Assert.Null(result.Error);
        var userId = Guid.ParseExact(result.Value!.UserId, "N");
        var expiry = _registry.GetUserExpiry(userId);
        Assert.NotNull(expiry);
        Assert.Equal("Temp link", expiry!.InviteLabel);
        Assert.Equal(0, _registry.GetInFlightUses(invite.Id));
    }

    [Fact]
    public async Task CreateFailureReleasesReservationSoInviteCanBeRetried()
    {
        var invite = CreateRecord("retry-me", maxUses: 1);
        _registry.CreateInvite(invite);
        _provisioner.NextFailure = ProvisionFailure.UsernameTaken;

        var failed = await _service.RedeemAsync("retry-me", new RedeemInviteRequest { Username = "Luigi", Password = "password123" }, DefaultIp, Ct);
        Assert.Equal(InviteError.UsernameTaken, failed.Error);
        Assert.Equal(0, _registry.GetInFlightUses(invite.Id));

        _provisioner.NextFailure = null;
        var ok = await _service.RedeemAsync("retry-me", new RedeemInviteRequest { Username = "Luigi", Password = "password123" }, DefaultIp, Ct);
        Assert.Null(ok.Error);
    }

    [Fact]
    public async Task CreateExceptionReleasesReservation()
    {
        var invite = CreateRecord("throw-me", maxUses: 1);
        _registry.CreateInvite(invite);
        _provisioner.OnCreateAsync = (_, _, _, _) => throw new InvalidOperationException("boom");

        await Assert.ThrowsAsync<InvalidOperationException>(() =>
            _service.RedeemAsync("throw-me", new RedeemInviteRequest { Username = "Luigi", Password = "password123" }, DefaultIp, Ct));
        Assert.Equal(0, _registry.GetInFlightUses(invite.Id));
    }

    [Fact]
    public void AdminCreateUpdateDeleteAndOverviewWork()
    {
        var created = _service.Create(new CreateInviteRequest
        {
            Label = "Nuovi amici",
            MaxUses = 5,
            UserDurationMinutes = 1440,
            TemplateUserId = _template.Id.ToString("N"),
        }, AdminId);
        Assert.Null(created.Error);
        Assert.Equal(InviteRules.RandomCodeLength, created.Value!.Code.Length);
        Assert.Equal("Template", created.Value.TemplateUserName);
        Assert.False(created.Value.TemplateMissing);

        var second = _service.Create(new CreateInviteRequest { Code = "custom-slug" }, AdminId);
        Assert.Null(second.Error);
        Assert.Equal(InviteError.CodeTaken, _service.Create(new CreateInviteRequest { Code = "CUSTOM-SLUG" }, AdminId).Error);
        Assert.Equal(InviteError.InvalidCode, _service.Create(new CreateInviteRequest { Code = "a" }, AdminId).Error);
        Assert.Equal(InviteError.InvalidSettings, _service.Create(new CreateInviteRequest { MaxUses = 0 }, AdminId).Error);
        Assert.Equal(InviteError.InvalidSettings, _service.Create(new CreateInviteRequest { UserDurationMinutes = 1 }, AdminId).Error);
        Assert.Equal(InviteError.InvalidSettings, _service.Create(new CreateInviteRequest { Label = new string('x', 101) }, AdminId).Error);
        Assert.Equal(InviteError.InvalidSettings, _service.Create(new CreateInviteRequest { TemplateUserId = "not-a-guid" }, AdminId).Error);
        Assert.Equal(InviteError.TemplateMissing, _service.Create(new CreateInviteRequest { TemplateUserId = Guid.NewGuid().ToString("N") }, AdminId).Error);

        var id = Guid.ParseExact(created.Value.Id, "N");
        Assert.Equal(
            InviteError.CodeTaken,
            _service.Update(id, new UpdateInviteRequest { Code = "custom-slug" }, AdminId).Error);
        Assert.Equal(
            InviteError.UnknownInvite,
            _service.Update(Guid.NewGuid(), new UpdateInviteRequest { Code = "other-slug" }, AdminId).Error);

        var updated = _service.Update(id, new UpdateInviteRequest
        {
            Code = "renamed-slug",
            Label = "Aggiornato",
            MaxUses = 10,
            UserDurationMinutes = 2880,
            Revoked = true,
        }, AdminId);
        Assert.Null(updated.Error);
        Assert.Equal("renamed-slug", updated.Value!.Code);
        Assert.Equal(InviteRules.StatusRevoked, updated.Value.Status);

        var overview = _service.Overview();
        Assert.Equal(2, overview.Invites.Count);
        Assert.Equal("Template", overview.Settings.DefaultTemplateUserName);
        Assert.False(overview.Settings.DefaultTemplateMissing);

        Assert.Equal(InviteError.UnknownInvite, _service.Delete(Guid.NewGuid(), AdminId));
        Assert.Null(_service.Delete(id, AdminId));
        Assert.Single(_service.Overview().Invites);
    }

    [Fact]
    public async Task UpdateSlugPreservesUsesRedeemedByAndInFlightUses()
    {
        var invite = CreateRecord("orig-slug", maxUses: 3);
        _registry.CreateInvite(invite);
        Assert.Null((await _service.RedeemAsync("orig-slug", new RedeemInviteRequest { Username = "First", Password = "password123" }, DefaultIp, Ct)).Error);
        Assert.True(_registry.TryReserveRedemption("orig-slug", "Second", _template.Id, _time.GetUtcNow(), out var res, out _));

        var updated = _service.Update(invite.Id, new UpdateInviteRequest { Code = "new-slug", MaxUses = 3 }, AdminId);

        Assert.Null(updated.Error);
        Assert.Equal("new-slug", updated.Value!.Code);
        Assert.Equal(1, updated.Value.Uses);
        Assert.Single(updated.Value.RedeemedBy);
        Assert.Equal(1, _registry.GetInFlightUses(invite.Id));
        _registry.ReleaseReservation(res!);
    }

    [Fact]
    public void UpdateSettingsValidatesAndPersists()
    {
        Assert.Equal(
            InviteError.InvalidSettings,
            _service.UpdateSettings(new UpdateInviteSettingsRequest { PublicUrl = "ftp://bad", ExpiryWarningHours = 24 }, AdminId).Error);
        Assert.Equal(
            InviteError.InvalidSettings,
            _service.UpdateSettings(new UpdateInviteSettingsRequest { PublicUrl = "https://wf.example.com", ExpiryWarningHours = 169 }, AdminId).Error);
        Assert.Equal(
            InviteError.InvalidSettings,
            _service.UpdateSettings(new UpdateInviteSettingsRequest { PublicUrl = "https://wf.example.com", ExpiryWarningHours = -1 }, AdminId).Error);
        Assert.Equal(
            InviteError.InvalidSettings,
            _service.UpdateSettings(new UpdateInviteSettingsRequest { DefaultTemplateUserId = "nope", ExpiryWarningHours = 24 }, AdminId).Error);
        Assert.Equal(
            InviteError.TemplateMissing,
            _service.UpdateSettings(new UpdateInviteSettingsRequest { DefaultTemplateUserId = Guid.NewGuid().ToString("N"), ExpiryWarningHours = 24 }, AdminId).Error);

        var ok = _service.UpdateSettings(new UpdateInviteSettingsRequest
        {
            PublicUrl = "https://wf.example.com/wonderflix/",
            DefaultTemplateUserId = _template.Id.ToString("N"),
            ExpiryWarningHours = 48,
        }, AdminId);
        Assert.Null(ok.Error);
        Assert.Equal("https://wf.example.com/wonderflix", ok.Value!.PublicUrl);
        Assert.Equal(_template.Id.ToString("N"), ok.Value.DefaultTemplateUserId);
        Assert.Equal("Template", ok.Value.DefaultTemplateUserName);
        Assert.False(ok.Value.DefaultTemplateMissing);
        Assert.Equal(48, ok.Value.ExpiryWarningHours);
    }

    [Fact]
    public async Task SetUserExpiryAndSetUserEnabledEnforceGuardsAndClearPastExpiry()
    {
        var mario = _server.AddUser("Mario", enabled: false);
        var otherAdmin = _server.AddUser("OtherAdmin", isAdmin: true);
        var selfUser = _server.AddUser("Self");

        Assert.Equal(InviteError.UnknownUser, await _service.SetUserExpiryAsync(Guid.NewGuid(), _time.GetUtcNow().AddDays(7), true, AdminId));
        Assert.Equal(InviteError.NotAllowed, await _service.SetUserExpiryAsync(otherAdmin.Id, _time.GetUtcNow().AddDays(7), true, AdminId));
        Assert.Equal(InviteError.NotAllowed, await _service.SetUserExpiryAsync(selfUser.Id, _time.GetUtcNow().AddDays(7), true, selfUser.Id));
        Assert.Equal(InviteError.InvalidSettings, await _service.SetUserExpiryAsync(mario.Id, _time.GetUtcNow(), false, AdminId));

        // Scadenza passata simulata (come utente già disabilitato dall'enforcer).
        var past = _time.GetUtcNow().AddHours(-1);
        _registry.SetUserExpiry(mario.Id, past, clearDisabledAt: false);
        _registry.MarkExpiredDisabled(mario.Id, past, past);
        _registry.MarkWarningSent(mario.Id, past, past.AddHours(-24));
        _registry.MarkAdminWarningSent(mario.Id, past, past.AddHours(-24));

        // Extend con reEnable=true riabilita e pulisce DisabledAt + flag di avviso.
        var future = _time.GetUtcNow().AddDays(7);
        Assert.Null(await _service.SetUserExpiryAsync(mario.Id, future, reEnable: true, AdminId));
        Assert.True(_server.GetUser(mario.Id)!.Enabled);
        var updated = _registry.GetUserExpiry(mario.Id)!;
        Assert.Equal(future, updated.ExpiresAt);
        Assert.Null(updated.DisabledAt);
        Assert.Null(updated.WarningSentAt);
        Assert.Null(updated.AdminWarningSentAt);

        // Rimozione scadenza con null.
        Assert.Null(await _service.SetUserExpiryAsync(mario.Id, null, reEnable: false, AdminId));
        Assert.Null(_registry.GetUserExpiry(mario.Id));

        // Guard di SetUserEnabledAsync.
        Assert.Equal(InviteError.UnknownUser, await _service.SetUserEnabledAsync(Guid.NewGuid(), false, AdminId));
        Assert.Equal(InviteError.NotAllowed, await _service.SetUserEnabledAsync(otherAdmin.Id, false, AdminId));
        Assert.Equal(InviteError.NotAllowed, await _service.SetUserEnabledAsync(selfUser.Id, false, selfUser.Id));

        // Riattivazione manuale di un utente con scadenza passata rimuove la scadenza.
        _registry.SetUserExpiry(mario.Id, past, clearDisabledAt: false);
        Assert.Null(await _service.SetUserEnabledAsync(mario.Id, false, AdminId));
        Assert.False(_server.GetUser(mario.Id)!.Enabled);
        Assert.Null(await _service.SetUserEnabledAsync(mario.Id, true, AdminId));
        Assert.True(_server.GetUser(mario.Id)!.Enabled);
        Assert.Null(_registry.GetUserExpiry(mario.Id));
    }

    [Fact]
    public void AccountAdminAndContactLinkingExposeExpiryFieldsWhenRegistryInjected()
    {
        var mario = _server.AddUser("Mario");
        var expiresAt = _time.GetUtcNow().AddDays(3);
        var warnedAt = _time.GetUtcNow().AddHours(-2);
        _registry.SetUserExpiry(mario.Id, expiresAt, clearDisabledAt: false, inviteLabel: "Gruppo D&D");
        _registry.MarkWarningSent(mario.Id, expiresAt, warnedAt);
        _registry.MarkExpiredDisabled(mario.Id, expiresAt, _time.GetUtcNow());

        var sender = new AccountSender(_discord, new FakeMailSender(), _accountSettings, _time);
        var admin = new AccountAdmin(
            _server, _contacts, new CodeBook(_time), sender, _discord, _accountSettings, _inbox, _time, NullLogger<AccountAdmin>.Instance, _registry);
        var linking = new ContactLinking(
            _contacts, new CodeBook(_time), _limiter, _discord, new FakePasswordCheck(), sender, _accountSettings, _inbox, _time, NullLogger<ContactLinking>.Instance, _registry);

        var dto = admin.Users().Single(u => u.Id == mario.Id.ToString("N"));
        Assert.Equal(expiresAt, dto.ExpiresAt);
        Assert.Equal("Gruppo D&D", dto.InviteLabel);
        Assert.Equal(warnedAt, dto.WarningSentAt);
        Assert.True(dto.ExpiredDisabled);
        Assert.Equal(expiresAt, linking.Get(mario.Id).AccountExpiresAt);
        Assert.Same(_registry, admin.Invites);
        Assert.Same(_registry, linking.Invites);
    }

    private InviteRecord CreateRecord(
        string code,
        string? label = null,
        DateTimeOffset? expiresAt = null,
        int? maxUses = null,
        int uses = 0,
        int? userDurationMinutes = null,
        Guid? templateUserId = null,
        bool revoked = false) => new()
        {
            Id = Guid.NewGuid(),
            Code = code,
            Label = label,
            CreatedAt = _time.GetUtcNow(),
            ExpiresAt = expiresAt,
            MaxUses = maxUses,
            Uses = uses,
            UserDurationMinutes = userDurationMinutes,
            TemplateUserId = templateUserId,
            Revoked = revoked,
        };

    private async Task WaitForAlertAsync(Guid adminId, string type)
    {
        for (var i = 0; i < 50; i++)
        {
            if (_inbox.Get(adminId).Entries.Any(e => e.Type == type))
            {
                return;
            }

            await Task.Delay(10);
        }
    }

    internal sealed class FakeInviteSettings : IInviteSettings
    {
        public string PublicUrl { get; set; } = string.Empty;

        public Guid? DefaultTemplateUserId { get; set; }

        public bool HasInvalidDefaultTemplate { get; set; }

        public int ExpiryWarningHours { get; set; } = 24;

        public void Update(string publicUrl, Guid? defaultTemplateUserId, int expiryWarningHours)
        {
            PublicUrl = publicUrl;
            DefaultTemplateUserId = defaultTemplateUserId;
            HasInvalidDefaultTemplate = false;
            ExpiryWarningHours = expiryWarningHours;
        }
    }

    internal sealed class FakeUserProvisioner(FakeServer server) : IUserProvisioner
    {
        public sealed record CreatedUser(Guid UserId, string Username, string Password, Guid? TemplateUserId, CancellationToken Token);

        public List<CreatedUser> Created { get; } = [];

        public CreatedUser? LastCreated => Created.LastOrDefault();

        public ProvisionFailure? NextFailure { get; set; }

        public Func<string, string, Guid?, CancellationToken, Task<ProvisionResult?>>? OnCreateAsync { get; set; }

        public Func<Guid, bool, CancellationToken, Task<bool?>>? OnSetEnabledAsync { get; set; }

        public List<(Guid UserId, bool Enabled)> EnabledCalls { get; } = [];

        public bool UserExistsByName(string username) =>
            server.Users.Values.Any(u => string.Equals(u.Name, username, StringComparison.OrdinalIgnoreCase));

        public bool TemplateExists(Guid userId) => server.Users.ContainsKey(userId);

        public async Task<ProvisionResult> CreateUserAsync(
            string username, string password, Guid? templateUserId, CancellationToken cancellationToken)
        {
            if (OnCreateAsync is not null && await OnCreateAsync(username, password, templateUserId, cancellationToken) is { } overrideResult)
            {
                return overrideResult;
            }

            if (NextFailure is { } failure)
            {
                return ProvisionResult.Fail(failure);
            }

            var user = server.AddUser(username);
            var entry = new CreatedUser(user.Id, username, password, templateUserId, cancellationToken);
            Created.Add(entry);
            return ProvisionResult.Ok(user.Id);
        }

        public async Task<bool> SetUserEnabledAsync(Guid userId, bool enabled, CancellationToken cancellationToken)
        {
            EnabledCalls.Add((userId, enabled));
            if (OnSetEnabledAsync is not null && await OnSetEnabledAsync(userId, enabled, cancellationToken) is { } overrideResult)
            {
                return overrideResult;
            }

            if (!server.Users.TryGetValue(userId, out var user))
            {
                return false;
            }

            server.Users[userId] = user with { Enabled = enabled };
            return true;
        }
    }
}
