using System.Reflection;
using Jellyfin.Database.Implementations.Entities;
using Jellyfin.Plugin.WonderFlixWatchParty.Account;
using Jellyfin.Plugin.WonderFlixWatchParty.Api;
using Jellyfin.Plugin.WonderFlixWatchParty.Hub;
using Jellyfin.Plugin.WonderFlixWatchParty.Invites;
using Jellyfin.Plugin.WonderFlixWatchParty.Protocol;
using MediaBrowser.Common.Api;
using MediaBrowser.Controller.Net;
using Microsoft.AspNetCore.Authorization;
using Microsoft.AspNetCore.Http;
using Microsoft.AspNetCore.Mvc;
using Microsoft.Extensions.Logging.Abstractions;
using Microsoft.Extensions.Time.Testing;
using Xunit;

namespace Jellyfin.Plugin.WonderFlixWatchParty.Tests;

public sealed class InvitesControllerTests : IDisposable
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
    private readonly RateLimiter _limiter;
    private readonly AccountSender _sender;
    private readonly InviteService _service;
    private readonly UserExpiryEnforcer _enforcer;
    private readonly UserRef _template;
    private readonly User _adminUser = new("peach", "provider", "reset");

    public InvitesControllerTests()
    {
        _provisioner = new InviteServiceTests.FakeUserProvisioner(_server);
        _contacts = TestAccount.Registry(_folder);
        _registry = new InviteRegistry(
            new InviteStore(_folder.InvitesFile, NullLogger<InviteStore>.Instance),
            NullLogger<InviteRegistry>.Instance);
        _inbox = TestInbox.Create(_server, _folder, _time);
        _alerts = new AdminAlerts(_inbox, _server, _time, NullLogger<AdminAlerts>.Instance);
        _limiter = new RateLimiter(_time);
        _sender = new AccountSender(_discord, _mail, _accountSettings, _time);
        _server.Users[_adminUser.Id] = new UserRef(_adminUser.Id, "peach", true, true, IsAdmin: true);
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
            NullLogger<InviteService>.Instance,
            _alerts);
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

    private InvitesPublicController PublicController(System.Net.IPAddress? remoteIp = null)
    {
        var context = new DefaultHttpContext();
        context.Connection.RemoteIpAddress = remoteIp;
        return new InvitesPublicController(_service)
        {
            ControllerContext = new ControllerContext { HttpContext = context },
        };
    }

    private InvitesAdminController AdminController()
    {
        var auth = new AuthorizationInfo { DeviceId = "d", Client = "WonderFlix", User = _adminUser, IsAuthenticated = true };
        return new InvitesAdminController(new FakeAuthorizationContext(auth), _service)
        {
            ControllerContext = new ControllerContext { HttpContext = new DefaultHttpContext() },
        };
    }

    private static void AssertInviteError(int status, string code, IActionResult? result)
    {
        Assert.NotNull(result);
        Assert.Equal(status, ActionResults.Status(result));
        var dto = Assert.IsType<InviteErrorDto>(Assert.IsType<ObjectResult>(result).Value);
        Assert.Equal(code, dto.Code);
    }

    private InviteRecord SeedInvite(
        string code,
        DateTimeOffset? expiresAt = null,
        int? maxUses = null,
        int uses = 0,
        int? userDurationMinutes = null,
        Guid? templateUserId = null,
        bool revoked = false)
    {
        var record = new InviteRecord
        {
            Id = Guid.NewGuid(),
            Code = code,
            Label = "Label " + code,
            CreatedAt = _time.GetUtcNow().AddMinutes(-5),
            ExpiresAt = expiresAt,
            MaxUses = maxUses,
            Uses = uses,
            UserDurationMinutes = userDurationMinutes,
            TemplateUserId = templateUserId,
            Revoked = revoked,
            RedeemedBy = [],
        };
        Assert.Equal(InviteRegistryStatus.Ok, _registry.CreateInvite(record));
        return record;
    }

    [Fact]
    public void InviteErrorsMapAllValuesAndNeverReturn404()
    {
        var expected = new Dictionary<InviteError, int>
        {
            [InviteError.InvalidInvite] = 400,
            [InviteError.InvalidCode] = 400,
            [InviteError.InvalidUsername] = 400,
            [InviteError.WeakPassword] = 400,
            [InviteError.InvalidEmail] = 400,
            [InviteError.InvalidDiscord] = 400,
            [InviteError.MemberNotFound] = 400,
            [InviteError.InvalidSettings] = 400,
            [InviteError.UnknownInvite] = 400,
            [InviteError.UnknownUser] = 400,
            [InviteError.NotAllowed] = 403,
            [InviteError.UsernameTaken] = 409,
            [InviteError.CodeTaken] = 409,
            [InviteError.TemplateMissing] = 409,
            [InviteError.InviteExpired] = 410,
            [InviteError.InviteExhausted] = 410,
            [InviteError.InviteRevoked] = 410,
            [InviteError.RateLimited] = 429,
            [InviteError.SendFailed] = 502,
            [InviteError.ChannelOff] = 503,
        };

        var allValues = Enum.GetValues<InviteError>();
        Assert.Equal(allValues.Length, expected.Count);

        foreach (var error in allValues)
        {
            var result = InviteErrors.Result(error);
            Assert.NotEqual(StatusCodes.Status404NotFound, result.StatusCode);
            Assert.Equal(expected[error], result.StatusCode);
            var dto = Assert.IsType<InviteErrorDto>(result.Value);
            Assert.Equal(error.ToString(), dto.Code);
        }
    }

    [Fact]
    public void PublicControllerAttributesAndSizeLimit()
    {
        Assert.NotNull(typeof(InvitesPublicController).GetCustomAttribute<AllowAnonymousAttribute>());
        Assert.Empty(typeof(InvitesPublicController).GetCustomAttributes<AuthorizeAttribute>());
        Assert.Equal(
            "WonderFlixWatchParty/Invites/Public",
            typeof(InvitesPublicController).GetCustomAttribute<RouteAttribute>()!.Template);

        var redeem = typeof(InvitesPublicController).GetMethod(nameof(InvitesPublicController.Redeem))!;
        var sizeLimit = Assert.Single(redeem.GetCustomAttributes<RequestSizeLimitAttribute>());
        // L'attributo non espone il valore: si legge il campo privato (come in SubtitlesControllerTests).
        var bytes = (long)typeof(RequestSizeLimitAttribute)
            .GetField("_bytes", BindingFlags.NonPublic | BindingFlags.Instance)!.GetValue(sizeLimit)!;
        Assert.Equal(8192L, bytes);
    }

    [Fact]
    public void AdminControllerAttributes()
    {
        var authorize = Assert.Single(typeof(InvitesAdminController).GetCustomAttributes<AuthorizeAttribute>());
        Assert.Equal(Policies.RequiresElevation, authorize.Policy);
        Assert.Equal(
            "WonderFlixWatchParty/Invites/Admin",
            typeof(InvitesAdminController).GetCustomAttribute<RouteAttribute>()!.Template);
    }

    [Fact]
    public void PublicGetReturns200GoneAndFallbackUnknownIp()
    {
        SeedInvite("active-one", userDurationMinutes: 120);
        SeedInvite("expired-one", expiresAt: _time.GetUtcNow());
        SeedInvite("used-one", maxUses: 1, uses: 1);
        SeedInvite("revoked-one", revoked: true);
        SeedInvite("bad-template", templateUserId: Guid.NewGuid());

        // Missing RemoteIpAddress falls back to "unknown" and still enforces rate limits on that bucket.
        var controller = PublicController(remoteIp: null);

        var ok = controller.Get("active-one");
        Assert.NotNull(ok.Value);
        Assert.Equal("active-one", ok.Value!.Code);
        Assert.Equal(120, ok.Value.UserDurationMinutes);

        AssertInviteError(410, "InviteExpired", controller.Get("expired-one").Result);
        AssertInviteError(410, "InviteExhausted", controller.Get("used-one").Result);
        AssertInviteError(410, "InviteRevoked", controller.Get("revoked-one").Result);
        AssertInviteError(409, "TemplateMissing", controller.Get("bad-template").Result);
        AssertInviteError(400, "InvalidInvite", controller.Get("does-not-exist").Result);

        // Drive the "unknown" IP bucket to rate limit to prove the fallback key is active.
        IActionResult? limited = null;
        for (var i = 0; i < 40; i++)
        {
            var res = controller.Get("active-one").Result;
            if (res is not null)
            {
                limited = res;
                break;
            }
        }

        AssertInviteError(429, "RateLimited", limited);
    }

    [Fact]
    public async Task PublicRedeemReturns201CreatedAndMappedErrors()
    {
        SeedInvite("join-now", maxUses: 2, userDurationMinutes: 60);
        var controller = PublicController(System.Net.IPAddress.Parse("203.0.113.5"));

        var created = await controller.Redeem("join-now", new RedeemInviteRequest
        {
            Username = "luigi",
            Password = "secure-password-1",
            Language = "en",
        });

        var objectResult = Assert.IsType<ObjectResult>(created.Result);
        Assert.Equal(StatusCodes.Status201Created, objectResult.StatusCode);
        var body = Assert.IsType<RedeemInviteResponse>(objectResult.Value);
        Assert.Equal("luigi", body.Username);
        Assert.Equal(_time.GetUtcNow().AddMinutes(60), body.ExpiresAt);

        // Duplicate username -> 409 Conflict.
        var dup = await controller.Redeem("join-now", new RedeemInviteRequest
        {
            Username = "luigi",
            Password = "secure-password-1",
        });
        AssertInviteError(409, "UsernameTaken", dup.Result);

        // Discord send failure -> 502 BadGateway.
        _discord.SearchFails = true;
        var sendFail = await controller.Redeem("join-now", new RedeemInviteRequest
        {
            Username = "toad",
            Password = "secure-password-1",
            Discord = "toad_user",
        });
        AssertInviteError(502, "SendFailed", sendFail.Result);

        // Disabled email channel -> 503 ServiceUnavailable.
        _accountSettings.SmtpHost = string.Empty;
        var channelOff = await controller.Redeem("join-now", new RedeemInviteRequest
        {
            Username = "yoshi",
            Password = "secure-password-1",
            Email = "yoshi@example.com",
        });
        AssertInviteError(503, "ChannelOff", channelOff.Result);

        // Rate limiting -> 429 TooManyRequests.
        var rateController = PublicController(System.Net.IPAddress.Parse("203.0.113.9"));
        IActionResult? limited = null;
        for (var i = 0; i < 20; i++)
        {
            var res = await rateController.Redeem("join-now", new RedeemInviteRequest
            {
                Username = "a",
                Password = "bad",
            });
            if (ActionResults.Status(res.Result!) == StatusCodes.Status429TooManyRequests)
            {
                limited = res.Result;
                break;
            }
        }

        AssertInviteError(429, "RateLimited", limited);
    }

    [Fact]
    public async Task AdminCrudSettingsExpiryAndEnabledRoutes()
    {
        var controller = AdminController();

        // Create -> 201 Created.
        var createResult = await controller.Create(new CreateInviteRequest
        {
            Code = "summer-trial",
            Label = "Summer",
            MaxUses = 3,
            UserDurationMinutes = 1440,
        });
        var createdObject = Assert.IsType<ObjectResult>(createResult.Result);
        Assert.Equal(StatusCodes.Status201Created, createdObject.StatusCode);
        var createdDto = Assert.IsType<AdminInviteDto>(createdObject.Value);
        Assert.Equal("summer-trial", createdDto.Code);

        // Overview -> 200.
        var overview = controller.GetOverview().Value!;
        Assert.Single(overview.Invites);
        Assert.Equal(_template.Id.ToString("N"), overview.Settings.DefaultTemplateUserId);

        // Update -> 200, invalid or unknown GUID -> 400 UnknownInvite (never 404).
        AssertInviteError(400, "UnknownInvite", (await controller.Update("not-a-guid", new UpdateInviteRequest { Code = "valid-code" })).Result);
        AssertInviteError(400, "UnknownInvite", (await controller.Update(Guid.NewGuid().ToString("N"), new UpdateInviteRequest { Code = "valid-code" })).Result);
        var updated = (await controller.Update(createdDto.Id, new UpdateInviteRequest
        {
            Code = "summer-trial-2",
            Label = "Summer Updated",
            MaxUses = 5,
            UserDurationMinutes = 2880,
            Revoked = true,
        })).Value!;
        Assert.Equal("summer-trial-2", updated.Code);
        Assert.True(updated.Revoked);

        // Settings -> 200.
        var settingsDto = (await controller.UpdateSettings(new UpdateInviteSettingsRequest
        {
            PublicUrl = "https://wf.example.com/wonderflix",
            DefaultTemplateUserId = _template.Id.ToString("N"),
            ExpiryWarningHours = 12,
        })).Value!;
        Assert.Equal("https://wf.example.com/wonderflix", settingsDto.PublicUrl);
        Assert.Equal(12, settingsDto.ExpiryWarningHours);

        // Expiry -> invalid/unknown GUID -> 400 UnknownUser, null body -> 400 InvalidSettings, valid -> 204.
        var mario = _server.AddUser("Mario");
        AssertInviteError(400, "UnknownUser", await controller.SetUserExpiry("not-a-guid", new SetUserExpiryRequest()));
        AssertInviteError(400, "UnknownUser", await controller.SetUserExpiry(Guid.NewGuid().ToString("N"), new SetUserExpiryRequest()));
        AssertInviteError(400, "InvalidSettings", await controller.SetUserExpiry(mario.Id.ToString("N"), null));
        Assert.Equal(204, ActionResults.Status(await controller.SetUserExpiry(
            mario.Id.ToString("N"),
            new SetUserExpiryRequest { ExpiresAt = _time.GetUtcNow().AddDays(2) })));
        Assert.Equal(_time.GetUtcNow().AddDays(2), _registry.GetUserExpiry(mario.Id)!.ExpiresAt);

        // Enabled -> invalid/unknown GUID -> 400 UnknownUser, null body -> 400 InvalidSettings, valid -> 204.
        AssertInviteError(400, "UnknownUser", await controller.SetUserEnabled("not-a-guid", new SetUserEnabledRequest { Enabled = false }));
        AssertInviteError(400, "UnknownUser", await controller.SetUserEnabled(Guid.NewGuid().ToString("N"), new SetUserEnabledRequest { Enabled = false }));
        AssertInviteError(400, "InvalidSettings", await controller.SetUserEnabled(mario.Id.ToString("N"), null));
        Assert.Equal(204, ActionResults.Status(await controller.SetUserEnabled(
            mario.Id.ToString("N"),
            new SetUserEnabledRequest { Enabled = false })));
        Assert.False(_server.GetUser(mario.Id)!.Enabled);

        // Delete -> invalid/unknown GUID -> 400 UnknownInvite, valid -> 204.
        AssertInviteError(400, "UnknownInvite", await controller.Delete("not-a-guid"));
        AssertInviteError(400, "UnknownInvite", await controller.Delete(Guid.NewGuid().ToString("N")));
        Assert.Equal(204, ActionResults.Status(await controller.Delete(createdDto.Id)));
        Assert.Empty(controller.GetOverview().Value!.Invites);
    }

    [Fact]
    public async Task HostedServiceLoadsAndRunsEnforcerOnInterval()
    {
        var mario = _server.AddUser("Mario");
        _registry.SetUserExpiry(mario.Id, _time.GetUtcNow().AddMinutes(1), clearDisabledAt: false);

        using var service = new InvitesHostedService(
            _registry,
            _enforcer,
            _time,
            NullLogger<InvitesHostedService>.Instance);

        await service.StartAsync(Ct);
        Assert.Equal(TimeSpan.FromMinutes(1), InvitesHostedService.FirstRun);
        Assert.Equal(TimeSpan.FromMinutes(1), InvitesHostedService.Interval);

        _time.Advance(TimeSpan.FromMinutes(1));
        using var timeout = new CancellationTokenSource(TimeSpan.FromSeconds(5));
        while (_server.GetUser(mario.Id)!.Enabled)
        {
            await Task.Delay(10, timeout.Token);
        }

        await service.StopAsync(Ct);
    }
}
