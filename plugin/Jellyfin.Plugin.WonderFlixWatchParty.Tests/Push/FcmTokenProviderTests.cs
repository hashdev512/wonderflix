using System.Net;
using System.Security.Cryptography;
using System.Text;
using System.Text.Json;
using Jellyfin.Plugin.WonderFlixWatchParty.Configuration;
using Jellyfin.Plugin.WonderFlixWatchParty.Push;
using Microsoft.Extensions.Time.Testing;
using Xunit;

namespace Jellyfin.Plugin.WonderFlixWatchParty.Tests;

public class FcmTokenProviderTests : IDisposable
{
    private const string ProjectId = "wonderflix-123";
    private const string ClientEmail = "fcm@wonderflix-123.iam.gserviceaccount.com";
    private static readonly DateTimeOffset StartTime = new(2026, 12, 20, 12, 0, 0, TimeSpan.Zero);
    private static readonly CancellationToken Ct = CancellationToken.None;

    private readonly FakeDiscordHttp _http = new();
    private readonly RecordingLogger<FcmTokenProvider> _logger = new();
    private readonly FakeTimeProvider _time = new(StartTime);
    private readonly RSA _rsa = RSA.Create(2048);
    private readonly string _pem;
    private PluginConfiguration? _config;
    private readonly FcmTokenProvider _provider;

    public FcmTokenProviderTests()
    {
        _pem = _rsa.ExportPkcs8PrivateKeyPem();
        _config = new PluginConfiguration { FcmServiceAccountJson = ServiceAccountJson(_pem, ProjectId, ClientEmail) };
        _provider = new FcmTokenProvider(() => _config, _http, _time, _logger);
    }

    public void Dispose()
    {
        _provider.Dispose();
        _rsa.Dispose();
        GC.SuppressFinalize(this);
    }

    private static string ServiceAccountJson(string pem, string projectId, string clientEmail, string? tokenUri = null)
    {
        var payload = new Dictionary<string, object?>
        {
            ["project_id"] = projectId,
            ["client_email"] = clientEmail,
            ["private_key"] = pem,
        };
        if (tokenUri is not null)
        {
            payload["token_uri"] = tokenUri;
        }

        return JsonSerializer.Serialize(payload);
    }

    private static Dictionary<string, string> ParseForm(string body)
    {
        var result = new Dictionary<string, string>(StringComparer.Ordinal);
        foreach (var pair in body.Split('&', StringSplitOptions.RemoveEmptyEntries))
        {
            var idx = pair.IndexOf('=');
            Assert.True(idx > 0, $"Malformed form pair: {pair}");
            var key = Uri.UnescapeDataString(pair[..idx].Replace('+', ' '));
            var value = Uri.UnescapeDataString(pair[(idx + 1)..].Replace('+', ' '));
            result[key] = value;
        }

        return result;
    }

    private static HttpResponseMessage TokenResponse(string accessToken, int expiresInSeconds = 3600) =>
        FakeDiscordHttp.Json(
            HttpStatusCode.OK,
            JsonSerializer.Serialize(new { access_token = accessToken, expires_in = expiresInSeconds, token_type = "Bearer" }));

    private void AssertLogsDoNotContainSecrets(params string[] secrets)
    {
        Assert.DoesNotContain(_logger.Entries, e => e.Message.Contains("PRIVATE KEY", StringComparison.OrdinalIgnoreCase));
        Assert.DoesNotContain(_logger.Entries, e => e.Message.Contains(_pem, StringComparison.Ordinal));
        foreach (var secret in secrets)
        {
            Assert.DoesNotContain(_logger.Entries, e => e.Message.Contains(secret, StringComparison.Ordinal));
        }
    }

    [Fact]
    public void TryGetAccount_ReflectsConfigValidity()
    {
        _config = null;
        Assert.False(_provider.TryGetAccount(out var missing));
        Assert.Null(missing);

        _config = new PluginConfiguration { FcmServiceAccountJson = string.Empty };
        Assert.False(_provider.TryGetAccount(out var empty));
        Assert.Null(empty);

        _config = new PluginConfiguration { FcmServiceAccountJson = "{invalid" };
        Assert.False(_provider.TryGetAccount(out var invalid));
        Assert.Null(invalid);

        _config = new PluginConfiguration { FcmServiceAccountJson = ServiceAccountJson(_pem, ProjectId, ClientEmail) };
        Assert.True(_provider.TryGetAccount(out var valid));
        Assert.NotNull(valid);
        Assert.Equal(ProjectId, valid.ProjectId);
        Assert.Equal(ClientEmail, valid.ClientEmail);
    }

    [Theory]
    [InlineData(false)]
    [InlineData(true)]
    public async Task GetAccessTokenAsync_UnconfiguredOrInvalidJson_ReturnsNullWithoutHttpCall(bool invalidJson)
    {
        _config = invalidJson
            ? new PluginConfiguration { FcmServiceAccountJson = "{invalid" }
            : new PluginConfiguration { FcmServiceAccountJson = string.Empty };

        var token = await _provider.GetAccessTokenAsync(Ct);

        Assert.Null(token);
        Assert.Empty(_http.Requests);
    }

    [Fact]
    public async Task GetAccessTokenAsync_NullConfig_ReturnsNullWithoutHttpCall()
    {
        _config = null;

        var token = await _provider.GetAccessTokenAsync(Ct);

        Assert.Null(token);
        Assert.Empty(_http.Requests);
    }

    [Fact]
    public async Task GetAccessTokenAsync_SendsValidSignedJwtToHardcodedGoogleEndpointIgnoringTokenUri()
    {
        _config = new PluginConfiguration
        {
            FcmServiceAccountJson = ServiceAccountJson(_pem, ProjectId, ClientEmail, tokenUri: "https://evil.example/steal"),
        };

        HttpRequestMessage? seen = null;
        string? seenBody = null;
        _http.Respond = async (request, ct) =>
        {
            seen = request;
            seenBody = await request.Content!.ReadAsStringAsync(ct);
            return TokenResponse("access-token-secret");
        };

        var token = await _provider.GetAccessTokenAsync(Ct);

        Assert.Equal("access-token-secret", token);
        Assert.NotNull(seen);
        Assert.Equal(FcmPushTransport.HttpClientName, _http.LastClientName);
        Assert.Equal(HttpMethod.Post, seen.Method);
        Assert.Equal("https://oauth2.googleapis.com/token", seen.RequestUri!.ToString());
        Assert.Equal("application/x-www-form-urlencoded", seen.Content!.Headers.ContentType!.MediaType);

        var form = ParseForm(seenBody!);
        Assert.Equal("urn:ietf:params:oauth:grant-type:jwt-bearer", form["grant_type"]);
        var jwt = form["assertion"];
        var parts = jwt.Split('.');
        Assert.Equal(3, parts.Length);

        using var header = JsonDocument.Parse(Base64Url.Decode(parts[0]));
        Assert.Equal("RS256", header.RootElement.GetProperty("alg").GetString());
        Assert.Equal("JWT", header.RootElement.GetProperty("typ").GetString());

        using var claims = JsonDocument.Parse(Base64Url.Decode(parts[1]));
        var iat = StartTime.ToUnixTimeSeconds();
        Assert.Equal(ClientEmail, claims.RootElement.GetProperty("iss").GetString());
        Assert.Equal(FcmTokenProvider.Scope, claims.RootElement.GetProperty("scope").GetString());
        Assert.Equal(FcmTokenProvider.TokenEndpoint, claims.RootElement.GetProperty("aud").GetString());
        Assert.Equal(iat, claims.RootElement.GetProperty("iat").GetInt64());
        Assert.Equal(iat + 3600, claims.RootElement.GetProperty("exp").GetInt64());

        Assert.True(_rsa.VerifyData(
            Encoding.ASCII.GetBytes(parts[0] + "." + parts[1]),
            Base64Url.Decode(parts[2]),
            HashAlgorithmName.SHA256,
            RSASignaturePadding.Pkcs1));

        AssertLogsDoNotContainSecrets("access-token-secret", jwt);
    }

    [Fact]
    public async Task GetAccessTokenAsync_CachesUntilRefreshMarginAndRefreshesAtMargin()
    {
        var calls = 0;
        _http.Respond = (_, _) => Task.FromResult(TokenResponse($"tok-{Interlocked.Increment(ref calls)}", expiresInSeconds: 3600));

        var first = await _provider.GetAccessTokenAsync(Ct);
        _time.Advance(TimeSpan.FromMinutes(55) - TimeSpan.FromSeconds(1));
        var cached = await _provider.GetAccessTokenAsync(Ct);

        Assert.Equal("tok-1", first);
        Assert.Equal("tok-1", cached);
        Assert.Equal(1, calls);

        _time.Advance(TimeSpan.FromSeconds(1));
        var refreshed = await _provider.GetAccessTokenAsync(Ct);

        Assert.Equal("tok-2", refreshed);
        Assert.Equal(2, calls);
    }

    [Fact]
    public async Task GetAccessTokenAsync_DeduplicatesConcurrentRequests()
    {
        var calls = 0;
        var entered = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
        var release = new TaskCompletionSource<HttpResponseMessage>(TaskCreationOptions.RunContinuationsAsynchronously);

        _http.Respond = (_, _) =>
        {
            Interlocked.Increment(ref calls);
            entered.TrySetResult();
            return release.Task;
        };

        var tasks = Enumerable.Range(0, 5).Select(_ => _provider.GetAccessTokenAsync(Ct)).ToArray();
        await entered.Task.WaitAsync(TimeSpan.FromSeconds(5));
        release.SetResult(TokenResponse("shared-token"));
        var results = await Task.WhenAll(tasks);

        Assert.Equal(1, calls);
        Assert.All(results, t => Assert.Equal("shared-token", t));
    }

    [Fact]
    public async Task Invalidate_ForcesFreshTokenExchange()
    {
        var calls = 0;
        _http.Respond = (_, _) => Task.FromResult(TokenResponse($"tok-{Interlocked.Increment(ref calls)}"));

        Assert.Equal("tok-1", await _provider.GetAccessTokenAsync(Ct));
        _provider.Invalidate();
        Assert.Equal("tok-2", await _provider.GetAccessTokenAsync(Ct));
        Assert.Equal(2, calls);
    }

    [Fact]
    public async Task GetAccessTokenAsync_ConfigChangedToAnotherAccount_InvalidatesCacheAndUsesNewAccount()
    {
        const string otherEmail = "other@other-proj-456.iam.gserviceaccount.com";
        using var otherRsa = RSA.Create(2048);
        var otherPem = otherRsa.ExportPkcs8PrivateKeyPem();

        var issValues = new List<string?>();
        var calls = 0;
        _http.Respond = async (request, ct) =>
        {
            var form = ParseForm(await request.Content!.ReadAsStringAsync(ct));
            using var claims = JsonDocument.Parse(Base64Url.Decode(form["assertion"].Split('.')[1]));
            issValues.Add(claims.RootElement.GetProperty("iss").GetString());
            return TokenResponse($"tok-{Interlocked.Increment(ref calls)}");
        };

        Assert.Equal("tok-1", await _provider.GetAccessTokenAsync(Ct));

        _config = new PluginConfiguration { FcmServiceAccountJson = ServiceAccountJson(otherPem, "other-proj-456", otherEmail) };

        Assert.Equal("tok-2", await _provider.GetAccessTokenAsync(Ct));
        Assert.Equal(2, calls);
        Assert.Equal(new string?[] { ClientEmail, otherEmail }, issValues);
    }

    [Theory]
    [InlineData("")]
    [InlineData("{invalid")]
    public async Task GetAccessTokenAsync_ConfigChangedToEmptyOrInvalid_ReturnsNullWithoutUsingStaleCache(string newJson)
    {
        var calls = 0;
        _http.Respond = (_, _) => Task.FromResult(TokenResponse($"tok-{Interlocked.Increment(ref calls)}"));

        Assert.Equal("tok-1", await _provider.GetAccessTokenAsync(Ct));

        _config = new PluginConfiguration { FcmServiceAccountJson = newJson };

        Assert.Null(await _provider.GetAccessTokenAsync(Ct));
        Assert.Equal(1, calls);
    }

    [Theory]
    [InlineData(HttpStatusCode.BadRequest, "{\"error\":\"invalid_grant\",\"error_description\":\"secret-oauth-body\"}")]
    [InlineData(HttpStatusCode.InternalServerError, "server error secret-oauth-body")]
    [InlineData(HttpStatusCode.OK, "not-valid-json")]
    [InlineData(HttpStatusCode.OK, "{\"expires_in\":3600}")]
    [InlineData(HttpStatusCode.OK, "{\"access_token\":\"\",\"expires_in\":3600}")]
    public async Task GetAccessTokenAsync_ErrorOrMalformedResponse_ReturnsNullAndDoesNotLogSecrets(
        HttpStatusCode status, string responseBody)
    {
        string? assertion = null;
        _http.Respond = async (request, ct) =>
        {
            assertion = ParseForm(await request.Content!.ReadAsStringAsync(ct))["assertion"];
            return FakeDiscordHttp.Json(status, responseBody);
        };

        var token = await _provider.GetAccessTokenAsync(Ct);

        Assert.Null(token);
        Assert.NotNull(assertion);
        AssertLogsDoNotContainSecrets(assertion, "secret-oauth-body");
    }

    [Fact]
    public async Task GetAccessTokenAsync_Timeout_ReturnsNullAndDoesNotLogSecrets()
    {
        string? assertion = null;
        _http.Respond = async (request, ct) =>
        {
            assertion = ParseForm(await request.Content!.ReadAsStringAsync(ct))["assertion"];
            _time.Advance(FcmTokenProvider.DefaultTimeout);
            await Task.Delay(Timeout.Infinite, ct);
            return TokenResponse("never-returned-token");
        };

        var token = await _provider.GetAccessTokenAsync(Ct);

        Assert.Null(token);
        Assert.NotNull(assertion);
        AssertLogsDoNotContainSecrets(assertion, "never-returned-token");
    }

    [Fact]
    public async Task GetAccessTokenAsync_CallerCancellationPropagates()
    {
        using var cts = new CancellationTokenSource();
        _http.Respond = async (_, ct) =>
        {
            await cts.CancelAsync();
            await Task.Delay(Timeout.Infinite, ct);
            return TokenResponse("never-returned-token");
        };

        await Assert.ThrowsAnyAsync<OperationCanceledException>(() => _provider.GetAccessTokenAsync(cts.Token));
    }

    [Fact]
    public async Task Invalidate_DuringInFlightRefresh_DoesNotCacheStaleToken()
    {
        var calls = 0;
        var firstEntered = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
        var releaseFirst = new TaskCompletionSource<HttpResponseMessage>(TaskCreationOptions.RunContinuationsAsynchronously);

        _http.Respond = (_, _) =>
        {
            var call = Interlocked.Increment(ref calls);
            if (call == 1)
            {
                firstEntered.TrySetResult();
                return releaseFirst.Task;
            }

            return Task.FromResult(TokenResponse("fresh-token"));
        };

        var firstTask = _provider.GetAccessTokenAsync(Ct);
        await firstEntered.Task.WaitAsync(TimeSpan.FromSeconds(5));

        _provider.Invalidate();
        releaseFirst.SetResult(TokenResponse("stale-token"));
        await firstTask;

        var second = await _provider.GetAccessTokenAsync(Ct);

        Assert.Equal("fresh-token", second);
        Assert.Equal(2, calls);
    }
}
