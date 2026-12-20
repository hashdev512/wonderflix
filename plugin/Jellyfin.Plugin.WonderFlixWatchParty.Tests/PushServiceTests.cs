using System.Security.Cryptography;
using System.Text;
using System.Text.Json;
using Jellyfin.Plugin.WonderFlixWatchParty.Hub;
using Jellyfin.Plugin.WonderFlixWatchParty.Protocol;
using Jellyfin.Plugin.WonderFlixWatchParty.Push;
using Microsoft.Extensions.Logging;
using Microsoft.Extensions.Logging.Abstractions;
using Xunit;

namespace Jellyfin.Plugin.WonderFlixWatchParty.Tests;

public sealed class PushServiceTests : IDisposable
{
    private readonly TempFolder _folder = new();
    private readonly FakeServer _server = new();
    private readonly FakePushTransport _transport = new();
    private readonly FakeDeviceAccess _devices = new();
    private readonly FailingUsers _users;
    private readonly PushService _push;
    private readonly UserRef _mario;

    // Le chiavi private dei browser finti, per endpoint: servono a decifrare.
    private readonly Dictionary<string, (ECDiffieHellman Key, byte[] Auth)> _browsers = [];

    public PushServiceTests()
    {
        _users = new FailingUsers(_server);
        _push = new PushService(
            new NotificationStore(_folder.NotificationsFile, NullLogger<NotificationStore>.Instance),
            new VapidKeyProvider(() => null, () => { }),
            _transport,
            _devices,
            _users,
            TimeProvider.System,
            NullLogger<PushService>.Instance);
        _mario = _server.AddUser("Mario");
    }

    public void Dispose()
    {
        foreach (var (key, _) in _browsers.Values)
        {
            key.Dispose();
        }

        _folder.Dispose();
    }

    /// <summary>Gli utenti di FakeServer, con una lettura che lancia per gli utenti in <see cref="Failing"/>.</summary>
    private sealed class FailingUsers(FakeServer server) : IUserDirectory
    {
        public HashSet<Guid> Failing { get; } = [];

        public IReadOnlyList<UserRef> GetUsers() => server.GetUsers();

        public UserRef? GetUser(Guid userId) =>
            Failing.Contains(userId) ? throw new InvalidOperationException("database non disponibile") : server.GetUser(userId);
    }

    private static InboxEntry Entry(string type = InboxEntryTypes.Announcement) =>
        new() { Id = "voce-1", Type = type, Text = "Stasera si guarda Dune", Percent = 92 };

    /// <summary>Iscrive un browser finto con chiavi vere e dà accesso al suo dispositivo.</summary>
    private string Subscribe(UserRef user, string name, string? language = "it", string? device = null)
    {
        var key = ECDiffieHellman.Create(ECCurve.NamedCurves.nistP256);
        var auth = RandomNumberGenerator.GetBytes(16);
        var endpoint = $"https://fcm.googleapis.com/fcm/send/{name}";
        _browsers[endpoint] = (key, auth);
        var request = new SubscribeRequest
        {
            Endpoint = endpoint, P256dh = Base64Url.Encode(Point(key)), Auth = Base64Url.Encode(auth), Language = language,
        };
        Assert.Equal(HubStatus.Ok, _push.Subscribe(user.Id, device ?? $"dev-{name}", request));
        _devices.Allow(user.Id, device ?? $"dev-{name}");
        return endpoint;
    }

    private Task Deliver(UserRef user, InboxEntry entry) => _push.DeliverAsync([(user.Id, entry)]);

    private static byte[] Point(ECDiffieHellman key)
    {
        var q = key.ExportParameters(false).Q;
        return [0x04, .. q.X!, .. q.Y!];
    }

    // Il contrario di WebPushCrypto.Encrypt (RFC 8291), dalla parte del browser.
    private JsonElement Decrypt(SentPush sent)
    {
        var (key, auth) = _browsers[sent.Sub.Endpoint];
        var body = sent.Body;
        var salt = body[..16];
        var asPublic = body[21..86];
        using var server = ECDiffieHellman.Create(new ECParameters
        {
            Curve = ECCurve.NamedCurves.nistP256,
            Q = new ECPoint { X = asPublic[1..33], Y = asPublic[33..] },
        });
        var secret = key.DeriveRawSecretAgreement(server.PublicKey);
        var prkKey = HKDF.Extract(HashAlgorithmName.SHA256, secret, auth);
        var ikm = HKDF.Expand(HashAlgorithmName.SHA256, prkKey, 32, [.. "WebPush: info\0"u8, .. Point(key), .. asPublic]);
        var prk = HKDF.Extract(HashAlgorithmName.SHA256, ikm, salt);
        var cek = HKDF.Expand(HashAlgorithmName.SHA256, prk, 16, "Content-Encoding: aes128gcm\0"u8.ToArray());
        var nonce = HKDF.Expand(HashAlgorithmName.SHA256, prk, 12, "Content-Encoding: nonce\0"u8.ToArray());
        var plain = new byte[body.Length - 86 - 16];
        using var aes = new AesGcm(cek, 16);
        aes.Decrypt(nonce, body[86..^16], body[^16..], plain);
        Assert.Equal(0x02, plain[^1]);
        return JsonDocument.Parse(Encoding.UTF8.GetString(plain[..^1])).RootElement;
    }

    [Fact]
    public async Task Deliver_SendsToEveryDeviceOfUser()
    {
        var phone = Subscribe(_mario, "telefono");
        var laptop = Subscribe(_mario, "portatile");

        await Deliver(_mario, Entry());

        Assert.Equal([phone, laptop], _transport.Sent.Select(s => s.Sub.Endpoint).OrderDescending());
        Assert.All(_transport.Sent, s => Assert.StartsWith("vapid t=", s.Authorization));
    }

    [Fact]
    public async Task Deliver_SkipsDisabledType()
    {
        Subscribe(_mario, "telefono");
        Assert.True(_push.SetEnabled(_mario.Id, InboxEntryTypes.Announcement, false, isAdmin: false, isApprover: false));

        await Deliver(_mario, Entry());

        Assert.Empty(_transport.Sent);
    }

    [Fact]
    public async Task Deliver_AdminTypeToUserNoLongerAdmin_NotSent()
    {
        Subscribe(_mario, "telefono");

        await Deliver(_mario, Entry(InboxEntryTypes.DiskAlmostFull));

        Assert.Empty(_transport.Sent);
        _server.Users[_mario.Id] = _mario with { IsAdmin = true };
        await Deliver(_mario, Entry(InboxEntryTypes.DiskAlmostFull));
        Assert.Single(_transport.Sent);
    }

    [Fact]
    public async Task Deliver_DisabledUser_NotSentAndSubscriptionsKept()
    {
        Subscribe(_mario, "telefono");
        _server.Users[_mario.Id] = _mario with { Enabled = false };

        await Deliver(_mario, Entry());

        Assert.Empty(_transport.Sent);
        _server.Users[_mario.Id] = _mario;
        await Deliver(_mario, Entry());
        Assert.Single(_transport.Sent);
    }

    [Fact]
    public async Task Deliver_DeviceWithoutAccess_NotSentAndSubscriptionRemoved()
    {
        Subscribe(_mario, "telefono");
        var laptop = Subscribe(_mario, "portatile");
        _devices.Revoke(_mario.Id, "dev-telefono");

        await Deliver(_mario, Entry());

        Assert.Equal(laptop, Assert.Single(_transport.Sent).Sub.Endpoint);
        _devices.Allow(_mario.Id, "dev-telefono");
        _transport.Sent.Clear();
        await Deliver(_mario, Entry());
        Assert.Equal(laptop, Assert.Single(_transport.Sent).Sub.Endpoint);
        Assert.DoesNotContain("telefono", File.ReadAllText(_folder.NotificationsFile), StringComparison.Ordinal);
    }

    [Fact]
    public async Task Deliver_GoneRemovesOnlyThatSubscription()
    {
        var phone = Subscribe(_mario, "telefono");
        var laptop = Subscribe(_mario, "portatile");
        _transport.ResultFor[phone] = PushResult.Gone;

        await Deliver(_mario, Entry());

        Assert.Equal(2, _transport.Sent.Count);
        _transport.Sent.Clear();
        await Deliver(_mario, Entry());
        Assert.Equal(laptop, Assert.Single(_transport.Sent).Sub.Endpoint);
    }

    [Fact]
    public async Task Deliver_FailedKeepsSubscriptionAndOthersStillSent()
    {
        var phone = Subscribe(_mario, "telefono");
        Subscribe(_mario, "portatile");
        _transport.ResultFor[phone] = PushResult.Failed;

        await Deliver(_mario, Entry());
        await Deliver(_mario, Entry());

        Assert.Equal(4, _transport.Sent.Count);
    }

    [Fact]
    public async Task Deliver_BrokenSubscriptionDoesNotStopTheOthers()
    {
        // 65 byte con il prefisso giusto ma fuori dalla curva: Encrypt lancia.
        byte[] offCurve = [0x04, .. new byte[64]];
        Assert.Equal(HubStatus.Ok, _push.Subscribe(_mario.Id, "dev-rotto", new SubscribeRequest
        {
            Endpoint = "https://fcm.googleapis.com/fcm/send/rotto", P256dh = Base64Url.Encode(offCurve),
            Auth = Base64Url.Encode(new byte[16]), Language = "it",
        }));
        _devices.Allow(_mario.Id, "dev-rotto");
        var phone = Subscribe(_mario, "telefono");

        await Deliver(_mario, Entry());

        Assert.Equal(phone, Assert.Single(_transport.Sent).Sub.Endpoint);
    }

    [Fact]
    public async Task Deliver_PayloadHasNoSecrets()
    {
        Subscribe(_mario, "telefono");

        await Deliver(_mario, Entry());

        var payload = Decrypt(Assert.Single(_transport.Sent));
        Assert.Equal(["body", "route", "tag", "title"], payload.EnumerateObject().Select(p => p.Name).Order());
        Assert.Equal("voce-1", payload.GetProperty("tag").GetString());
        Assert.Equal("/inbox", payload.GetProperty("route").GetString());
        Assert.Equal("Stasera si guarda Dune", payload.GetProperty("body").GetString());
    }

    [Fact]
    public async Task Deliver_UsesSubscriptionLanguage()
    {
        var phone = Subscribe(_mario, "telefono", "it");
        var laptop = Subscribe(_mario, "portatile", "fr");

        await Deliver(_mario, Entry());

        var titles = _transport.Sent.ToDictionary(s => s.Sub.Endpoint, s => Decrypt(s).GetProperty("title").GetString());
        Assert.Equal("Annuncio", titles[phone]);
        Assert.Equal("Announcement", titles[laptop]);
    }

    [Fact]
    public async Task Deliver_UnknownTypeNotSent()
    {
        Subscribe(_mario, "telefono");

        await Deliver(_mario, Entry("Sconosciuto"));

        Assert.Empty(_transport.Sent);
    }

    [Theory]
    [InlineData("http://fcm.googleapis.com/x", 65, 16)]
    [InlineData("fcm.googleapis.com/x", 65, 16)]
    [InlineData("https://127.0.0.1/x", 65, 16)]
    [InlineData("https://evil.example/x", 65, 16)]
    [InlineData("https://evilgoogleapis.com/x", 65, 16)]
    [InlineData("https://fcm.googleapis.com/x", 33, 16)]
    [InlineData("https://fcm.googleapis.com/x", 65, 8)]
    public void Subscribe_RejectsBadEndpointOrKeys(string endpoint, int p256dhBytes, int authBytes)
    {
        var request = new SubscribeRequest
        {
            Endpoint = endpoint, P256dh = Base64Url.Encode(new byte[p256dhBytes]), Auth = Base64Url.Encode(new byte[authBytes]),
        };

        Assert.Equal(HubStatus.Invalid, _push.Subscribe(_mario.Id, "dev", request));
    }

    [Fact]
    public void Subscribe_RejectsEndpointLongerThan2048()
    {
        SubscribeRequest Request(int length) => new()
        {
            Endpoint = "https://fcm.googleapis.com/" + new string('x', length - "https://fcm.googleapis.com/".Length),
            P256dh = Base64Url.Encode(new byte[65]),
            Auth = Base64Url.Encode(new byte[16]),
        };

        Assert.Equal(HubStatus.Ok, _push.Subscribe(_mario.Id, "dev", Request(PushService.MaxEndpointLength)));
        Assert.Equal(HubStatus.Invalid, _push.Subscribe(_mario.Id, "dev", Request(PushService.MaxEndpointLength + 1)));
    }

    [Fact]
    public async Task Cleanup_DropsSubscriptionsOfDeletedUsers()
    {
        var luigi = _server.AddUser("Luigi");
        Subscribe(_mario, "telefono");
        Subscribe(luigi, "telefono");
        _server.Users.Remove(luigi.Id);

        Assert.Equal(1, _push.Cleanup());
        Assert.Equal(0, _push.Cleanup());

        _server.Users[luigi.Id] = luigi;
        await Deliver(luigi, Entry());
        await Deliver(_mario, Entry());
        Assert.Equal(_mario.Id, Assert.Single(_transport.Sent).Sub.UserId);
    }

    [Fact]
    public void Subscribe_RejectsKeysThatAreNotBase64Url()
    {
        var request = new SubscribeRequest { Endpoint = "https://fcm.googleapis.com/x", P256dh = "@@@@", Auth = "!!" };

        Assert.Equal(HubStatus.Invalid, _push.Subscribe(_mario.Id, "dev", request));
        Assert.Equal(HubStatus.Invalid, _push.Subscribe(_mario.Id, "dev", new SubscribeRequest()));
    }

    [Fact]
    public async Task Unsubscribe_RemovesOnlyTheCallersSubscription()
    {
        var phone = Subscribe(_mario, "telefono");
        var luigi = _server.AddUser("Luigi");
        Subscribe(luigi, "telefono");

        _push.Unsubscribe(_mario.Id, phone);
        await Deliver(_mario, Entry());
        await Deliver(luigi, Entry());

        Assert.Equal(luigi.Id, Assert.Single(_transport.Sent).Sub.UserId);
    }

    [Theory]
    [InlineData("https://web.push.apple.com/x")]
    [InlineData("https://fcm.googleapis.com/fcm/send/x")]
    [InlineData("https://wns2-par02p.notify.windows.com/w/?token=x")]
    [InlineData("https://updates.push.services.mozilla.com/wpush/v2/x")]
    [InlineData("https://FCM.GoogleAPIs.com/x")]
    public void Subscribe_AcceptsKnownPushServices(string endpoint)
    {
        var request = new SubscribeRequest
        {
            Endpoint = endpoint, P256dh = Base64Url.Encode(new byte[65]), Auth = Base64Url.Encode(new byte[16]),
        };

        Assert.Equal(HubStatus.Ok, _push.Subscribe(_mario.Id, "dev", request));
    }

    [Theory]
    [InlineData("")]
    [InlineData("   ")]
    [InlineData(null)]
    public void Subscribe_WithoutDeviceIsInvalid(string? device)
    {
        var request = new SubscribeRequest
        {
            Endpoint = "https://fcm.googleapis.com/x", P256dh = Base64Url.Encode(new byte[65]), Auth = Base64Url.Encode(new byte[16]),
        };

        Assert.Equal(HubStatus.Invalid, _push.Subscribe(_mario.Id, device, request));
    }

    [Theory]
    [InlineData("it", "Annuncio")]
    [InlineData("it-IT", "Annuncio")]
    [InlineData("IT", "Annuncio")]
    [InlineData("it_CH", "Annuncio")]
    [InlineData("en-US", "Announcement")]
    [InlineData("ita", "Announcement")]
    [InlineData(null, "Announcement")]
    public async Task Subscribe_LanguageByPrefix(string? language, string title)
    {
        Subscribe(_mario, "telefono", language);

        await Deliver(_mario, Entry());

        Assert.Equal(title, Decrypt(Assert.Single(_transport.Sent)).GetProperty("title").GetString());
    }

    [Fact]
    public async Task Deliver_AccessCheckThatThrowsDoesNotStopTheOthers()
    {
        Subscribe(_mario, "telefono");
        var laptop = Subscribe(_mario, "portatile");
        _devices.Failing.Add("dev-telefono");
        var luigi = _server.AddUser("Luigi");
        var luigiPhone = Subscribe(luigi, "luigi");

        await _push.DeliverAsync([(_mario.Id, Entry()), (luigi.Id, Entry())]);

        Assert.Equal([luigiPhone, laptop], _transport.Sent.Select(s => s.Sub.Endpoint).Order());
    }

    [Fact]
    public async Task Deliver_UserLookupThatThrowsDoesNotStopTheOtherEntries()
    {
        var luigi = _server.AddUser("Luigi");
        var luigiPhone = Subscribe(luigi, "luigi");
        Subscribe(_mario, "telefono");
        _users.Failing.Add(_mario.Id);

        await _push.DeliverAsync([(_mario.Id, Entry()), (luigi.Id, Entry())]);

        Assert.Equal(luigiPhone, Assert.Single(_transport.Sent).Sub.Endpoint);
    }

    [Fact]
    public async Task Deliver_NoAccess_KeepsSubscriptionRecreatedMeanwhile()
    {
        var phone = Subscribe(_mario, "telefono", device: "vecchio");
        _devices.Revoke(_mario.Id, "vecchio");
        // Durante il controllo il browser si iscrive di nuovo da una sessione nuova.
        _devices.BeforeCheck = (_, device) =>
        {
            if (device == "vecchio")
            {
                Subscribe(_mario, "telefono", device: "nuovo");
            }
        };

        await Deliver(_mario, Entry());
        _devices.BeforeCheck = null;
        await Deliver(_mario, Entry());

        var sent = Assert.Single(_transport.Sent);
        Assert.Equal((phone, "nuovo"), (sent.Sub.Endpoint, sent.Sub.DeviceId));
    }

    [Fact]
    public async Task Deliver_Gone_KeepsSubscriptionRecreatedMeanwhile()
    {
        var phone = Subscribe(_mario, "telefono");
        _transport.ResultFor[phone] = PushResult.Gone;
        // Mentre il servizio push risponde, il browser si iscrive di nuovo.
        _transport.BeforeResult = _ =>
        {
            _transport.BeforeResult = null;
            Subscribe(_mario, "telefono");
        };

        await Deliver(_mario, Entry());
        _transport.ResultFor.Clear();
        _transport.Sent.Clear();
        await Deliver(_mario, Entry());

        Assert.Equal(phone, Assert.Single(_transport.Sent).Sub.Endpoint);
    }

    [Fact]
    public void Get_ListsOnlyVisibleTypesInCatalogueOrder()
    {
        var plain = _push.Get(_mario.Id, isAdmin: false, isApprover: false);
        var approver = _push.Get(_mario.Id, isAdmin: false, isApprover: true);
        var admin = _push.Get(_mario.Id, isAdmin: true, isApprover: false);

        Assert.NotEmpty(plain.VapidPublicKey);
        Assert.DoesNotContain(plain.Types, t => t.Type is InboxEntryTypes.RequestPending or InboxEntryTypes.DiskAlmostFull);
        Assert.Contains(approver.Types, t => t.Type == InboxEntryTypes.RequestPending);
        Assert.DoesNotContain(approver.Types, t => t.Type == InboxEntryTypes.DiskAlmostFull);
        Assert.Contains(admin.Types, t => t.Type == InboxEntryTypes.DiskAlmostFull);
        Assert.Equal(NotificationCatalog.Types.Where(admin.Types.Select(t => t.Type).Contains), admin.Types.Select(t => t.Type));
        Assert.All(plain.Types, t => Assert.True(t.Enabled));
    }

    [Fact]
    public void SetEnabled_RefusesUnknownOrHiddenTypes()
    {
        Assert.False(_push.SetEnabled(_mario.Id, "Sconosciuto", false, isAdmin: true, isApprover: true));
        Assert.False(_push.SetEnabled(_mario.Id, InboxEntryTypes.DiskAlmostFull, false, isAdmin: false, isApprover: true));
        Assert.True(_push.SetEnabled(_mario.Id, InboxEntryTypes.Invite, false, isAdmin: false, isApprover: false));

        var invite = _push.Get(_mario.Id, isAdmin: false, isApprover: false).Types.Single(t => t.Type == InboxEntryTypes.Invite);
        Assert.False(invite.Enabled);
    }

    private sealed record SentFcm(string Token, string Title, string Body, string Route, string Tag);

    private sealed class FakeFcmPushTransport : IFcmPushTransport
    {
        public bool IsConfigured { get; set; } = true;

        public List<SentFcm> Sent { get; } = [];

        public PushResult Result { get; set; } = PushResult.Sent;

        public Dictionary<string, PushResult> ResultFor { get; } = [];

        public HashSet<string> Failing { get; } = [];

        public Action<string>? BeforeResult { get; set; }

        public Task<PushResult> SendAsync(string token, string title, string body, string route, string tag, CancellationToken ct)
        {
            Sent.Add(new SentFcm(token, title, body, route, tag));
            BeforeResult?.Invoke(token);
            if (Failing.Contains(token))
            {
                throw new InvalidOperationException($"fcm failure {token}");
            }

            return Task.FromResult(ResultFor.TryGetValue(token, out var result) ? result : Result);
        }
    }

    private PushService CreatePush(IFcmPushTransport? fcm, ILogger<PushService>? logger = null) =>
        new(
            new NotificationStore(_folder.NotificationsFile, NullLogger<NotificationStore>.Instance),
            new VapidKeyProvider(() => null, () => { }),
            _transport,
            _devices,
            _users,
            TimeProvider.System,
            logger ?? NullLogger<PushService>.Instance,
            fcm);

    private string SubscribeWeb(PushService push, UserRef user, string name, string? language = "it", string? device = null)
    {
        var key = ECDiffieHellman.Create(ECCurve.NamedCurves.nistP256);
        var auth = RandomNumberGenerator.GetBytes(16);
        var endpoint = $"https://fcm.googleapis.com/fcm/send/{name}";
        _browsers[endpoint] = (key, auth);
        var request = new SubscribeRequest
        {
            Endpoint = endpoint,
            P256dh = Base64Url.Encode(Point(key)),
            Auth = Base64Url.Encode(auth),
            Language = language,
        };
        Assert.Equal(HubStatus.Ok, push.Subscribe(user.Id, device ?? $"dev-{name}", request));
        _devices.Allow(user.Id, device ?? $"dev-{name}");
        return endpoint;
    }

    private void SubscribeFcm(PushService push, UserRef user, string token, string? language = "it", string? device = null)
    {
        var deviceId = device ?? $"fcm-dev-{token}";
        Assert.Equal(HubStatus.Ok, push.SubscribeFcm(user.Id, deviceId, new FcmSubscribeRequest { Token = token, Language = language }));
        _devices.Allow(user.Id, deviceId);
    }

    [Fact]
    public void Get_ReportsFcmAvailableFromTransport()
    {
        var nullTransport = CreatePush(null);
        Assert.False(nullTransport.Get(_mario.Id, isAdmin: false, isApprover: false).FcmAvailable);

        var fcm = new FakeFcmPushTransport { IsConfigured = false };
        var push = CreatePush(fcm);
        Assert.False(push.Get(_mario.Id, isAdmin: false, isApprover: false).FcmAvailable);

        fcm.IsConfigured = true;
        Assert.True(push.Get(_mario.Id, isAdmin: false, isApprover: false).FcmAvailable);
    }

    [Fact]
    public void SubscribeFcm_RejectsNullOrUnconfiguredTransportAndNullRequest()
    {
        var valid = new FcmSubscribeRequest { Token = "tok-valid", Language = "it" };
        Assert.Equal(HubStatus.Invalid, CreatePush(null).SubscribeFcm(_mario.Id, "dev-1", valid));

        var fcm = new FakeFcmPushTransport { IsConfigured = false };
        var push = CreatePush(fcm);
        Assert.Equal(HubStatus.Invalid, push.SubscribeFcm(_mario.Id, "dev-1", valid));

        fcm.IsConfigured = true;
        Assert.Equal(HubStatus.Invalid, push.SubscribeFcm(_mario.Id, "dev-1", null));
    }

    [Theory]
    [InlineData("")]
    [InlineData("   ")]
    [InlineData(null)]
    public void SubscribeFcm_WithoutDeviceOrTokenIsInvalid(string? value)
    {
        var push = CreatePush(new FakeFcmPushTransport());
        Assert.Equal(HubStatus.Invalid, push.SubscribeFcm(_mario.Id, value, new FcmSubscribeRequest { Token = "tok-valid" }));
        Assert.Equal(HubStatus.Invalid, push.SubscribeFcm(_mario.Id, "dev-1", new FcmSubscribeRequest { Token = value }));
    }

    [Fact]
    public void SubscribeFcm_EnforcesMaxTokenLength4096()
    {
        var push = CreatePush(new FakeFcmPushTransport());
        Assert.Equal(HubStatus.Ok, push.SubscribeFcm(_mario.Id, "dev-1", new FcmSubscribeRequest { Token = new string('t', 4096) }));
        Assert.Equal(HubStatus.Invalid, push.SubscribeFcm(_mario.Id, "dev-1", new FcmSubscribeRequest { Token = new string('t', 4097) }));
    }

    [Theory]
    [InlineData("it", "Annuncio")]
    [InlineData("it-IT", "Annuncio")]
    [InlineData("IT", "Annuncio")]
    [InlineData("it_CH", "Annuncio")]
    [InlineData("en-US", "Announcement")]
    [InlineData("ita", "Announcement")]
    [InlineData(null, "Announcement")]
    public async Task SubscribeFcm_LanguageByPrefix(string? language, string title)
    {
        var fcm = new FakeFcmPushTransport();
        var push = CreatePush(fcm);
        SubscribeFcm(push, _mario, "tok-lang", language);

        await push.DeliverAsync([(_mario.Id, Entry())]);

        Assert.Equal(title, Assert.Single(fcm.Sent).Title);
    }

    [Fact]
    public async Task Deliver_SendsBothWebPushAndFcmWithMatchingPayload()
    {
        var fcm = new FakeFcmPushTransport();
        var push = CreatePush(fcm);
        SubscribeWeb(push, _mario, "browser", "it");
        SubscribeFcm(push, _mario, "tok-android", "it");

        await push.DeliverAsync([(_mario.Id, Entry())]);

        var webPayload = Decrypt(Assert.Single(_transport.Sent));
        var sentFcm = Assert.Single(fcm.Sent);
        Assert.Equal("tok-android", sentFcm.Token);
        Assert.Equal(webPayload.GetProperty("title").GetString(), sentFcm.Title);
        Assert.Equal(webPayload.GetProperty("body").GetString(), sentFcm.Body);
        Assert.Equal(webPayload.GetProperty("route").GetString(), sentFcm.Route);
        Assert.Equal(webPayload.GetProperty("tag").GetString(), sentFcm.Tag);
    }

    [Fact]
    public async Task DeliverFcm_SkipsDisabledTypeUnknownTypeDisabledUserAndNonAdmin()
    {
        var fcm = new FakeFcmPushTransport();
        var push = CreatePush(fcm);
        SubscribeFcm(push, _mario, "tok-rules");

        await push.DeliverAsync([(_mario.Id, Entry("UnknownType"))]);
        Assert.Empty(fcm.Sent);

        await push.DeliverAsync([(_mario.Id, Entry(InboxEntryTypes.DiskAlmostFull))]);
        Assert.Empty(fcm.Sent);

        Assert.True(push.SetEnabled(_mario.Id, InboxEntryTypes.Announcement, false, isAdmin: false, isApprover: false));
        await push.DeliverAsync([(_mario.Id, Entry())]);
        Assert.Empty(fcm.Sent);
        Assert.True(push.SetEnabled(_mario.Id, InboxEntryTypes.Announcement, true, isAdmin: false, isApprover: false));

        _server.Users[_mario.Id] = _mario with { Enabled = false };
        await push.DeliverAsync([(_mario.Id, Entry())]);
        Assert.Empty(fcm.Sent);

        // Subscription is kept while user is disabled and succeeds again once re-enabled and promoted to admin.
        _server.Users[_mario.Id] = _mario with { Enabled = true, IsAdmin = true };
        await push.DeliverAsync([(_mario.Id, Entry(InboxEntryTypes.DiskAlmostFull))]);
        Assert.Single(fcm.Sent);
    }

    [Fact]
    public async Task DeliverFcm_SkipsAndKeepsSubscriptionWhenUnconfiguredAfterSubscribing()
    {
        var fcm = new FakeFcmPushTransport();
        var push = CreatePush(fcm);
        SubscribeFcm(push, _mario, "tok-later");

        fcm.IsConfigured = false;
        await push.DeliverAsync([(_mario.Id, Entry())]);
        Assert.Empty(fcm.Sent);

        fcm.IsConfigured = true;
        await push.DeliverAsync([(_mario.Id, Entry())]);
        Assert.Single(fcm.Sent);
    }

    [Fact]
    public async Task DeliverFcm_DeviceWithoutAccess_NotSentAndSubscriptionRemoved()
    {
        var fcm = new FakeFcmPushTransport();
        var push = CreatePush(fcm);
        SubscribeFcm(push, _mario, "tok-revoked", device: "dev-revoked");
        SubscribeFcm(push, _mario, "tok-active", device: "dev-active");
        _devices.Revoke(_mario.Id, "dev-revoked");

        await push.DeliverAsync([(_mario.Id, Entry())]);

        Assert.Equal("tok-active", Assert.Single(fcm.Sent).Token);
        Assert.DoesNotContain("tok-revoked", File.ReadAllText(_folder.NotificationsFile), StringComparison.Ordinal);

        _devices.Allow(_mario.Id, "dev-revoked");
        fcm.Sent.Clear();
        await push.DeliverAsync([(_mario.Id, Entry())]);
        Assert.Equal("tok-active", Assert.Single(fcm.Sent).Token);
    }

    [Fact]
    public async Task DeliverFcm_NoAccess_KeepsSubscriptionRecreatedMeanwhile()
    {
        var fcm = new FakeFcmPushTransport();
        var push = CreatePush(fcm);
        SubscribeFcm(push, _mario, "tok-race", device: "old-device");
        _devices.Revoke(_mario.Id, "old-device");
        _devices.BeforeCheck = (_, device) =>
        {
            if (device == "old-device")
            {
                SubscribeFcm(push, _mario, "tok-race", device: "new-device");
            }
        };

        await push.DeliverAsync([(_mario.Id, Entry())]);
        _devices.BeforeCheck = null;
        await push.DeliverAsync([(_mario.Id, Entry())]);

        Assert.Equal("tok-race", Assert.Single(fcm.Sent).Token);
    }

    [Fact]
    public async Task DeliverFcm_GoneRemovesOnlyThatSubscription()
    {
        var fcm = new FakeFcmPushTransport();
        var push = CreatePush(fcm);
        SubscribeFcm(push, _mario, "tok-gone");
        SubscribeFcm(push, _mario, "tok-keep");
        fcm.ResultFor["tok-gone"] = PushResult.Gone;

        await push.DeliverAsync([(_mario.Id, Entry())]);

        Assert.Equal(2, fcm.Sent.Count);
        fcm.Sent.Clear();
        await push.DeliverAsync([(_mario.Id, Entry())]);
        Assert.Equal("tok-keep", Assert.Single(fcm.Sent).Token);
    }

    [Fact]
    public async Task DeliverFcm_Gone_KeepsSubscriptionRecreatedMeanwhile()
    {
        var fcm = new FakeFcmPushTransport();
        var push = CreatePush(fcm);
        SubscribeFcm(push, _mario, "tok-gone-race");
        fcm.ResultFor["tok-gone-race"] = PushResult.Gone;
        fcm.BeforeResult = _ =>
        {
            fcm.BeforeResult = null;
            SubscribeFcm(push, _mario, "tok-gone-race");
        };

        await push.DeliverAsync([(_mario.Id, Entry())]);
        fcm.ResultFor.Clear();
        fcm.Sent.Clear();
        await push.DeliverAsync([(_mario.Id, Entry())]);

        Assert.Equal("tok-gone-race", Assert.Single(fcm.Sent).Token);
    }

    [Fact]
    public async Task DeliverFcm_FailedKeepsSubscriptionAndOthersStillSent()
    {
        var fcm = new FakeFcmPushTransport();
        var push = CreatePush(fcm);
        SubscribeFcm(push, _mario, "tok-fail");
        SubscribeFcm(push, _mario, "tok-ok");
        fcm.ResultFor["tok-fail"] = PushResult.Failed;

        await push.DeliverAsync([(_mario.Id, Entry())]);
        await push.DeliverAsync([(_mario.Id, Entry())]);

        Assert.Equal(4, fcm.Sent.Count);
    }

    [Fact]
    public async Task DeliverFcm_ExceptionsInSendOrAccessCheckDoNotStopOtherDeliveries()
    {
        var fcm = new FakeFcmPushTransport();
        var push = CreatePush(fcm);
        var browser = SubscribeWeb(push, _mario, "browser");
        SubscribeFcm(push, _mario, "tok-throws", device: "dev-throws");
        SubscribeFcm(push, _mario, "tok-access-throws", device: "dev-access-throws");
        SubscribeFcm(push, _mario, "tok-good", device: "dev-good");
        fcm.Failing.Add("tok-throws");
        _devices.Failing.Add("dev-access-throws");

        await push.DeliverAsync([(_mario.Id, Entry())]);

        Assert.Equal(browser, Assert.Single(_transport.Sent).Sub.Endpoint);
        Assert.Contains(fcm.Sent, s => s.Token == "tok-good");
    }

    [Fact]
    public async Task UnsubscribeFcm_RemovesOnlyTheCallersSubscription()
    {
        var fcm = new FakeFcmPushTransport();
        var push = CreatePush(fcm);
        var luigi = _server.AddUser("Luigi");
        SubscribeFcm(push, _mario, "shared-fcm-tok", device: "dev-mario");
        SubscribeFcm(push, luigi, "shared-fcm-tok", device: "dev-luigi");

        push.UnsubscribeFcm(_mario.Id, "shared-fcm-tok");
        await push.DeliverAsync([(_mario.Id, Entry()), (luigi.Id, Entry())]);

        Assert.Equal("shared-fcm-tok", Assert.Single(fcm.Sent).Token);
    }

    [Fact]
    public async Task Cleanup_DropsBothWebPushAndFcmSubscriptionsOfDeletedUsers()
    {
        var fcm = new FakeFcmPushTransport();
        var push = CreatePush(fcm);
        var luigi = _server.AddUser("Luigi");
        SubscribeWeb(push, _mario, "mario-web");
        SubscribeFcm(push, _mario, "mario-fcm");
        SubscribeWeb(push, luigi, "luigi-web");
        SubscribeFcm(push, luigi, "luigi-fcm");
        _server.Users.Remove(luigi.Id);

        Assert.Equal(2, push.Cleanup());
        Assert.Equal(0, push.Cleanup());

        _server.Users[luigi.Id] = luigi;
        await push.DeliverAsync([(luigi.Id, Entry()), (_mario.Id, Entry())]);
        Assert.Equal(_mario.Id, Assert.Single(_transport.Sent).Sub.UserId);
        Assert.Equal("mario-fcm", Assert.Single(fcm.Sent).Token);
    }

    [Fact]
    public async Task DeliverFcm_NeverLogsFcmToken()
    {
        const string secretToken = "SUPER-SECRET-FCM-TOKEN-12345";
        var logger = new RecordingLogger<PushService>();
        var fcm = new FakeFcmPushTransport();
        var push = CreatePush(fcm, logger);

        // Success
        SubscribeFcm(push, _mario, secretToken, device: "dev-secret");
        await push.DeliverAsync([(_mario.Id, Entry())]);

        // Gone
        fcm.ResultFor[secretToken] = PushResult.Gone;
        await push.DeliverAsync([(_mario.Id, Entry())]);
        fcm.ResultFor.Clear();

        // Thrown exception (with token embedded in exception message)
        SubscribeFcm(push, _mario, secretToken, device: "dev-secret");
        fcm.Failing.Add(secretToken);
        await push.DeliverAsync([(_mario.Id, Entry())]);
        fcm.Failing.Clear();

        // Revoked device
        _devices.Revoke(_mario.Id, "dev-secret");
        await push.DeliverAsync([(_mario.Id, Entry())]);

        Assert.NotEmpty(logger.Entries);
        Assert.All(logger.Entries, entry =>
        {
            Assert.DoesNotContain(secretToken, entry.Message, StringComparison.Ordinal);
            Assert.DoesNotContain(secretToken, entry.Exception?.ToString() ?? string.Empty, StringComparison.Ordinal);
        });
    }
}
