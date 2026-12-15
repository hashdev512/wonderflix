using System.Net;
using System.Text;
using Jellyfin.Plugin.WonderFlixWatchParty.Space;
using Xunit;

namespace Jellyfin.Plugin.WonderFlixWatchParty.Tests;

public class QbitClientTests
{
    private const string Torrents = """
        [{"hash":"abcdef0123456789","name":"Film.2026.1080p","size":5000000000,"progress":1,"ratio":1.5,
          "seeding_time":864000,"completion_on":1790000000,"added_on":1789990000,"tracker":"https://tracker.example/announce","state":"stalledUP",
          "save_path":"/srv/seedings","content_path":"/srv/seedings/Film.2026.1080p"}]
        """;

    private readonly FakeSeerrHttp _http = new();
    private readonly FakeSpaceSettings _settings = new() { QbitUrl = "http://qbit.example", QbitUser = "u", QbitPassword = "s3cretpw" };
    private readonly RecordingLogger<QbitClient> _logger = new();
    private readonly List<string?> _cookies = [];

    private QbitClient Client() => new(_http, _settings, _logger);

    private static HttpResponseMessage Login(string body = "Ok.", string? cookie = "SID=abc123; HttpOnly; path=/")
    {
        var response = new HttpResponseMessage(HttpStatusCode.OK) { Content = new StringContent(body, Encoding.UTF8, "text/plain") };
        if (cookie is not null)
        {
            response.Headers.Add("Set-Cookie", cookie);
        }

        return response;
    }

    // Le risposte per percorso: ogni elemento serve una volta, l'ultimo resta; ricorda il cookie di ogni richiesta.
    private void Script(Dictionary<string, Queue<Func<HttpResponseMessage>>> routes) =>
        _http.Respond = (request, _) =>
        {
            _cookies.Add(request.Headers.TryGetValues("Cookie", out var values) ? values.Single() : null);
            var queue = routes[request.RequestUri!.AbsolutePath];
            return Task.FromResult(queue.Count > 1 ? queue.Dequeue()() : queue.Peek()());
        };

    private static Queue<Func<HttpResponseMessage>> Seq(params Func<HttpResponseMessage>[] items) => new(items);

    private static HttpResponseMessage Status(HttpStatusCode status) => new(status);

    private static HttpResponseMessage JsonOk(string json) => FakeSeerrHttp.Json(HttpStatusCode.OK, json);

    private int Logins => _http.Requests.Count(r => r.Uri.AbsolutePath.EndsWith("/login", StringComparison.Ordinal));

    [Fact]
    public async Task TheLogIsReadWithTheNormalFilterOnly()
    {
        Script(new()
        {
            ["/api/v2/auth/login"] = Seq(() => Login()),
            ["/api/v2/log/main"] = Seq(() => JsonOk("""[{"id":7,"message":"Detected an attempt","timestamp":1762171200,"type":1}]""")),
        });

        var entries = await Client().GetLogAsync(CancellationToken.None);

        var entry = Assert.Single(entries);
        Assert.Equal((7, "Detected an attempt", 1762171200), (entry.Id, entry.Message, entry.Timestamp));
        Assert.Equal("?normal=true&info=false&warning=false&critical=false", _http.Requests.Last().Uri.Query);
    }

    [Fact]
    public async Task LoginThenListTorrents()
    {
        Script(new()
        {
            ["/api/v2/auth/login"] = Seq(() => Login()),
            ["/api/v2/torrents/info"] = Seq(() => JsonOk(Torrents)),
        });

        var torrents = await Client().GetTorrentsAsync(CancellationToken.None);

        Assert.Equal(2, _http.Requests.Count);
        Assert.Equal(HttpMethod.Post, _http.Requests[0].Method);
        Assert.Equal("http://qbit.example/api/v2/auth/login", _http.Requests[0].Uri.ToString());
        Assert.Equal("username=u&password=s3cretpw", _http.Requests[0].Body);
        Assert.Equal(HttpMethod.Get, _http.Requests[1].Method);
        Assert.Equal("http://qbit.example/api/v2/torrents/info", _http.Requests[1].Uri.ToString());
        Assert.Equal("SID=abc123", _cookies[1]);
        Assert.Equal(QbitClient.HttpClientName, _http.LastClientName);
        var torrent = Assert.Single(torrents);
        Assert.Equal("abcdef0123456789", torrent.Hash);
        Assert.Equal("Film.2026.1080p", torrent.Name);
        Assert.Equal(5000000000, torrent.Size);
        Assert.Equal(1.5, torrent.Ratio);
        Assert.Equal(864000, torrent.SeedingTime);
        Assert.Equal(1790000000, torrent.CompletionOn);
        Assert.Equal(1789990000, torrent.AddedOn);
        Assert.Equal("stalledUP", torrent.State);
        Assert.Equal("/srv/seedings", torrent.SavePath);
        Assert.Equal("/srv/seedings/Film.2026.1080p", torrent.ContentPath);
    }

    [Fact]
    public async Task TheSessionIsKeptBetweenCalls()
    {
        Script(new()
        {
            ["/api/v2/auth/login"] = Seq(() => Login()),
            ["/api/v2/torrents/info"] = Seq(() => JsonOk(Torrents)),
        });
        var client = Client();

        await client.GetTorrentsAsync(CancellationToken.None);
        await client.GetTorrentsAsync(CancellationToken.None);

        Assert.Equal(1, Logins);
    }

    [Fact]
    public async Task AnExpiredCookieLogsInAgainOnce()
    {
        Script(new()
        {
            ["/api/v2/auth/login"] = Seq(() => Login(cookie: "SID=first"), () => Login(cookie: "SID=second")),
            ["/api/v2/torrents/info"] = Seq(() => Status(HttpStatusCode.Forbidden), () => JsonOk(Torrents)),
        });

        var torrents = await Client().GetTorrentsAsync(CancellationToken.None);

        Assert.Single(torrents);
        Assert.Equal(2, Logins);
        Assert.Equal("SID=second", _cookies[^1]);
    }

    [Fact]
    public async Task ASecondForbiddenIsUnauthorized()
    {
        Script(new()
        {
            ["/api/v2/auth/login"] = Seq(() => Login()),
            ["/api/v2/torrents/info"] = Seq(() => Status(HttpStatusCode.Forbidden)),
        });

        var ex = await Assert.ThrowsAsync<QbitException>(() => Client().GetTorrentsAsync(CancellationToken.None));

        Assert.Equal(QbitError.Unauthorized, ex.Error);
        Assert.Equal(4, _http.Requests.Count); // login, info, login, info: mai un terzo tentativo
    }

    [Fact]
    public async Task WrongPasswordIsUnauthorized()
    {
        Script(new() { ["/api/v2/auth/login"] = Seq(() => Login("Fails.", "SID=x")) });

        var ex = await Assert.ThrowsAsync<QbitException>(() => Client().GetTorrentsAsync(CancellationToken.None));

        Assert.Equal(QbitError.Unauthorized, ex.Error);
    }

    [Fact]
    public async Task ALoginWithoutTheSessionCookieIsUnauthorized()
    {
        Script(new() { ["/api/v2/auth/login"] = Seq(() => Login("Ok.", null)) });

        var ex = await Assert.ThrowsAsync<QbitException>(() => Client().GetTorrentsAsync(CancellationToken.None));

        Assert.Equal(QbitError.Unauthorized, ex.Error);
    }

    [Fact]
    public async Task AForbiddenLoginIsUnauthorized()
    {
        Script(new() { ["/api/v2/auth/login"] = Seq(() => Status(HttpStatusCode.Forbidden)) });

        var ex = await Assert.ThrowsAsync<QbitException>(() => Client().GetTorrentsAsync(CancellationToken.None));

        Assert.Equal(QbitError.Unauthorized, ex.Error);
    }

    [Theory]
    [InlineData("")]
    [InlineData("  ")]
    public async Task WithoutAnAddressNothingIsCalled(string url)
    {
        _settings.QbitUrl = url;

        var ex = await Assert.ThrowsAsync<QbitException>(() => Client().GetTorrentsAsync(CancellationToken.None));

        Assert.Equal(QbitError.NotConfigured, ex.Error);
        Assert.Empty(_http.Requests);
    }

    [Fact]
    public async Task AServerErrorIsUnreachable()
    {
        Script(new()
        {
            ["/api/v2/auth/login"] = Seq(() => Login()),
            ["/api/v2/torrents/info"] = Seq(() => Status(HttpStatusCode.BadGateway)),
        });

        var ex = await Assert.ThrowsAsync<QbitException>(() => Client().GetTorrentsAsync(CancellationToken.None));

        Assert.Equal(QbitError.Unreachable, ex.Error);
    }

    [Fact]
    public async Task ADeadNetworkIsUnreachable()
    {
        _http.Respond = (_, _) => throw new HttpRequestException("rifiutata");

        var ex = await Assert.ThrowsAsync<QbitException>(() => Client().GetTorrentsAsync(CancellationToken.None));

        Assert.Equal(QbitError.Unreachable, ex.Error);
    }

    [Fact]
    public async Task FilesAskForTheHashAndANotFoundTrackerListIsNotFound()
    {
        Script(new()
        {
            ["/api/v2/auth/login"] = Seq(() => Login()),
            ["/api/v2/torrents/files"] = Seq(() => JsonOk("""[{"name":"Film/a.mkv","size":42}]""")),
            ["/api/v2/torrents/trackers"] = Seq(() => Status(HttpStatusCode.NotFound)),
        });
        var client = Client();

        var files = await client.GetFilesAsync("abc", CancellationToken.None);
        var ex = await Assert.ThrowsAsync<QbitException>(() => client.GetTrackersAsync("abc", CancellationToken.None));

        var file = Assert.Single(files);
        Assert.Equal("Film/a.mkv", file.Name);
        Assert.Equal(42, file.Size);
        Assert.Equal(QbitError.NotFound, ex.Error);
        Assert.Contains(_http.Requests, r => r.Uri.ToString() == "http://qbit.example/api/v2/torrents/files?hash=abc");
    }

    [Fact]
    public async Task TrackersAreRead()
    {
        Script(new()
        {
            ["/api/v2/auth/login"] = Seq(() => Login()),
            ["/api/v2/torrents/trackers"] = Seq(() => JsonOk("""[{"url":"** [DHT] **"},{"url":"https://t.example/announce"}]""")),
        });

        var trackers = await Client().GetTrackersAsync("abc", CancellationToken.None);

        Assert.Equal(["** [DHT] **", "https://t.example/announce"], trackers.Select(t => t.Url));
    }

    [Theory]
    [InlineData(true, "hashes=a%7Cb&deleteFiles=true")]
    [InlineData(false, "hashes=a%7Cb&deleteFiles=false")]
    public async Task DeleteSendsHashesAndTheFilesFlag(bool deleteFiles, string body)
    {
        Script(new()
        {
            ["/api/v2/auth/login"] = Seq(() => Login()),
            ["/api/v2/torrents/delete"] = Seq(() => Status(HttpStatusCode.OK)),
        });

        await Client().DeleteAsync(["a", "b"], deleteFiles, CancellationToken.None);

        var delete = _http.Requests.Single(r => r.Uri.AbsolutePath.EndsWith("/delete", StringComparison.Ordinal));
        Assert.Equal(HttpMethod.Post, delete.Method);
        Assert.Equal(body, delete.Body);
    }

    [Fact]
    public async Task DeletingNothingCallsNothing()
    {
        await Client().DeleteAsync([], true, CancellationToken.None);

        Assert.Empty(_http.Requests);
    }

    [Fact]
    public async Task ThePasswordTheCookieAndTheHashNeverReachTheLog()
    {
        Script(new()
        {
            ["/api/v2/auth/login"] = Seq(() => Login()),
            ["/api/v2/torrents/info"] = Seq(() => Status(HttpStatusCode.Forbidden)),
            ["/api/v2/torrents/files"] = Seq(() => Status(HttpStatusCode.NotFound)),
        });
        var client = Client();

        await Assert.ThrowsAsync<QbitException>(() => client.GetTorrentsAsync(CancellationToken.None));
        await Assert.ThrowsAsync<QbitException>(() => client.GetFilesAsync("0123456789abcdef", CancellationToken.None));

        Assert.NotEmpty(_logger.Entries);
        foreach (var (_, _, message) in _logger.Entries)
        {
            Assert.DoesNotContain("s3cretpw", message, StringComparison.Ordinal);
            Assert.DoesNotContain("abc123", message, StringComparison.Ordinal);
            Assert.DoesNotContain("SID", message, StringComparison.Ordinal);
            Assert.DoesNotContain("0123456789abcdef", message, StringComparison.Ordinal);
        }
    }

    // ---- AddAsync ----

    private static string Tag(string body) => System.Text.RegularExpressions.Regex.Match(body, "wonderflix,(wf-[0-9a-f]{8})").Groups[1].Value;

    [Theory]
    [InlineData("magnet:?xt=urn:btih:0123456789ABCDEF0123456789ABCDEF01234567&dn=Show", "0123456789abcdef0123456789abcdef01234567")]
    [InlineData("magnet:?dn=Show&xt=urn:btih:AERUKZ4JVPG66AJDIVTYTK6N54ASGRLH", "0123456789abcdef0123456789abcdef01234567")]
    public async Task QbitAddUsesMagnetHash(string magnet, string hash)
    {
        Script(new()
        {
            ["/api/v2/auth/login"] = Seq(() => Login()),
            ["/api/v2/torrents/add"] = Seq(() => new HttpResponseMessage(HttpStatusCode.OK) { Content = new StringContent("Ok.") }),
        });

        Assert.Equal(hash, await Client().AddAsync(magnet, "series", CancellationToken.None));

        var add = _http.Requests.Single(r => r.Uri.AbsolutePath == "/api/v2/torrents/add");
        Assert.Equal(HttpMethod.Post, add.Method);
        var form = System.Web.HttpUtility.ParseQueryString(add.Body!);
        Assert.Equal(magnet, form["urls"]);
        Assert.Equal("series", form["category"]);
        Assert.Matches("^wonderflix,wf-[0-9a-f]{8}$", form["tags"]);
        Assert.DoesNotContain(_http.Requests, r => r.Uri.AbsolutePath == "/api/v2/torrents/info");
    }

    [Fact]
    public async Task QbitAddTorrentFileFindsNewHash()
    {
        string? tag = null;
        Script(new()
        {
            ["/api/v2/auth/login"] = Seq(() => Login()),
            ["/prowlarr/11/download"] = Seq(() => new HttpResponseMessage(HttpStatusCode.OK) { Content = new ByteArrayContent("d8:announce0:e"u8.ToArray()) }),
            ["/api/v2/torrents/add"] = Seq(() => new HttpResponseMessage(HttpStatusCode.OK) { Content = new StringContent("Ok.") }),
            ["/api/v2/torrents/info"] = Seq(() => JsonOk("[]"), () => JsonOk("""[{"hash":"ABCDEF0123456789ABCDEF0123456789ABCDEF01"}]""")),
        });
        var client = new QbitClient(_http, _settings, _logger) { AddPoll = TimeSpan.Zero };

        var hash = await client.AddAsync("http://prowlarr.example/prowlarr/11/download?apikey=k3y&link=x", "radarr", CancellationToken.None);

        Assert.Equal("abcdef0123456789abcdef0123456789abcdef01", hash);
        var download = _http.Requests.Single(r => r.Uri.AbsolutePath == "/prowlarr/11/download");
        Assert.Equal(HttpMethod.Get, download.Method);
        var add = _http.Requests.Single(r => r.Uri.AbsolutePath == "/api/v2/torrents/add");
        Assert.Contains("name=torrents", add.Body);
        Assert.Contains("d8:announce0:e", add.Body);
        Assert.Contains("radarr", add.Body);
        tag = Tag(add.Body!);
        Assert.NotEmpty(tag);
        Assert.All(_http.Requests.Where(r => r.Uri.AbsolutePath == "/api/v2/torrents/info"), r => Assert.Equal("?tag=" + tag, r.Uri.Query));

        // Mai il link (ha la chiave di Prowlarr) nel registro.
        Assert.DoesNotContain(_logger.Entries.Select(e => e.Message), m => m.Contains("k3y", StringComparison.Ordinal) || m.Contains("prowlarr.example", StringComparison.Ordinal));
    }

    [Fact]
    public async Task QbitAddFollowsARedirectToAMagnet()
    {
        Script(new()
        {
            ["/api/v2/auth/login"] = Seq(() => Login()),
            ["/dl"] = Seq(() =>
            {
                var redirect = new HttpResponseMessage(HttpStatusCode.Found);
                redirect.Headers.Location = new Uri("magnet:?xt=urn:btih:0123456789abcdef0123456789abcdef01234567");
                return redirect;
            }),
            ["/api/v2/torrents/add"] = Seq(() => new HttpResponseMessage(HttpStatusCode.OK) { Content = new StringContent("Ok.") }),
        });

        Assert.Equal("0123456789abcdef0123456789abcdef01234567", await Client().AddAsync("http://prowlarr.example/dl", "series", CancellationToken.None));
        var form = System.Web.HttpUtility.ParseQueryString(_http.Requests.Single(r => r.Uri.AbsolutePath == "/api/v2/torrents/add").Body!);
        Assert.Equal("magnet:?xt=urn:btih:0123456789abcdef0123456789abcdef01234567", form["urls"]);
    }

    [Fact]
    public async Task QbitAddRefusedThrows()
    {
        Script(new()
        {
            ["/api/v2/auth/login"] = Seq(() => Login()),
            ["/api/v2/torrents/add"] = Seq(() => new HttpResponseMessage(HttpStatusCode.OK) { Content = new StringContent("Fails.") }),
        });

        var ex = await Assert.ThrowsAsync<QbitException>(() => Client().AddAsync("magnet:?xt=urn:btih:0123456789abcdef0123456789abcdef01234567", "series", CancellationToken.None));

        // Un rifiuto, non un qBittorrent che non risponde.
        Assert.Equal(QbitError.Refused, ex.Error);
    }

    [Fact]
    public async Task QbitAddTorrentThatNeverAppearsThrows()
    {
        Script(new()
        {
            ["/api/v2/auth/login"] = Seq(() => Login()),
            ["/dl"] = Seq(() => new HttpResponseMessage(HttpStatusCode.OK) { Content = new ByteArrayContent([1, 2, 3]) }),
            ["/api/v2/torrents/add"] = Seq(() => new HttpResponseMessage(HttpStatusCode.OK) { Content = new StringContent("Ok.") }),
            ["/api/v2/torrents/info"] = Seq(() => JsonOk("[]")),
        });
        var client = new QbitClient(_http, _settings, _logger) { AddPoll = TimeSpan.FromMilliseconds(10), AddWait = TimeSpan.FromMilliseconds(50) };

        await Assert.ThrowsAsync<QbitException>(() => client.AddAsync("http://prowlarr.example/dl", "series", CancellationToken.None));
    }
}
