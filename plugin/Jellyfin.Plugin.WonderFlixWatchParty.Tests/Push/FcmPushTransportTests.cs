using System.Net;
using System.Security.Cryptography;
using System.Text.Json;
using Jellyfin.Plugin.WonderFlixWatchParty.Configuration;
using Jellyfin.Plugin.WonderFlixWatchParty.Push;
using Microsoft.Extensions.DependencyInjection;
using Microsoft.Extensions.Logging;
using Microsoft.Extensions.Time.Testing;
using Xunit;

namespace Jellyfin.Plugin.WonderFlixWatchParty.Tests;

public class FcmPushTransportTests : IDisposable
{
    private const string ProjectId = "wonderflix-123";
    private const string ClientEmail = "fcm@wonderflix-123.iam.gserviceaccount.com";
    private const string DeviceToken = "fcm-device-token-secret-xyz";
    private const string AccessToken = "ya29.secret-access-token-abc";
    private static readonly DateTimeOffset StartTime = new(2026, 12, 20, 12, 0, 0, TimeSpan.Zero);
    private static readonly CancellationToken Ct = CancellationToken.None;
    private static readonly Uri TokenUri = new(FcmTokenProvider.TokenEndpoint);
    private static readonly Uri SendUri = new($"https://fcm.googleapis.com/v1/projects/{ProjectId}/messages:send");

    private readonly FakeDiscordHttp _http = new();
    private readonly RecordingLogger<FcmTokenProvider> _tokenLogger = new();
    private readonly RecordingLogger<FcmPushTransport> _logger = new();
    private readonly FakeTimeProvider _time = new(StartTime);
    private readonly RSA _rsa = RSA.Create(2048);
    private readonly string _pem;
    private PluginConfiguration? _config;
    private readonly FcmTokenProvider _tokenProvider;
    private readonly FcmPushTransport _transport;

    public FcmPushTransportTests()
    {
        _pem = _rsa.ExportPkcs8PrivateKeyPem();
        _config = new PluginConfiguration { FcmServiceAccountJson = ServiceAccountJson() };
        _tokenProvider = new FcmTokenProvider(() => _config, _http, _time, _tokenLogger);
        _transport = new FcmPushTransport(_tokenProvider, _http, _logger) { Time = _time };
    }

    public void Dispose()
    {
        _tokenProvider.Dispose();
        _rsa.Dispose();
        GC.SuppressFinalize(this);
    }

    private string ServiceAccountJson() =>
        JsonSerializer.Serialize(new
        {
            project_id = ProjectId,
            client_email = ClientEmail,
            private_key = _pem,
        });

    private static HttpResponseMessage TokenResponse(string accessToken = AccessToken) =>
        FakeDiscordHttp.Json(
            HttpStatusCode.OK,
            JsonSerializer.Serialize(new { access_token = accessToken, expires_in = 3600, token_type = "Bearer" }));

    private void AssertNoSecretLogs(params string[] extraSecrets)
    {
        var allLogs = _logger.Entries.Concat(_tokenLogger.Entries);
        foreach (var secret in extraSecrets.Concat([DeviceToken, AccessToken, _pem, "PRIVATE KEY"]))
        {
            Assert.DoesNotContain(allLogs, e => e.Message.Contains(secret, StringComparison.OrdinalIgnoreCase));
        }
    }

    [Fact]
    public void IsConfigured_ReflectsLiveConfig()
    {
        _config = null;
        Assert.False(_transport.IsConfigured);

        _config = new PluginConfiguration { FcmServiceAccountJson = string.Empty };
        Assert.False(_transport.IsConfigured);

        _config = new PluginConfiguration { FcmServiceAccountJson = "{invalid" };
        Assert.False(_transport.IsConfigured);

        _config = new PluginConfiguration { FcmServiceAccountJson = ServiceAccountJson() };
        Assert.True(_transport.IsConfigured);
    }

    [Theory]
    [InlineData("")]
    [InlineData("   ")]
    public async Task SendAsync_EmptyOrWhitespaceToken_ReturnsFailedWithoutHttpCall(string token)
    {
        var result = await _transport.SendAsync(token, "Title", "Body", "/route", "tag", Ct);

        Assert.Equal(PushResult.Failed, result);
        Assert.Empty(_http.Requests);
    }

    [Fact]
    public async Task SendAsync_Unconfigured_ReturnsFailedWithoutHttpCall()
    {
        _config = new PluginConfiguration { FcmServiceAccountJson = string.Empty };

        var result = await _transport.SendAsync(DeviceToken, "Title", "Body", "/route", "tag", Ct);

        Assert.Equal(PushResult.Failed, result);
        Assert.Empty(_http.Requests);
    }

    [Fact]
    public async Task SendAsync_Success_PostsDataOnlyHighPriorityPayloadWithBearerToken()
    {
        HttpRequestMessage? fcmRequest = null;
        string? fcmBody = null;
        var oauthCalls = 0;

        _http.Respond = async (request, ct) =>
        {
            if (request.RequestUri == TokenUri)
            {
                oauthCalls++;
                return TokenResponse();
            }

            fcmRequest = request;
            fcmBody = await request.Content!.ReadAsStringAsync(ct);
            return FakeDiscordHttp.Json(HttpStatusCode.OK, "{\"name\":\"projects/wonderflix-123/messages/1\"}");
        };

        var result = await _transport.SendAsync(DeviceToken, "Watch Party", "Starts now", "/party/42", "party-42", Ct);

        Assert.Equal(PushResult.Sent, result);
        Assert.Equal(1, oauthCalls);
        Assert.Equal(FcmPushTransport.HttpClientName, _http.LastClientName);
        Assert.NotNull(fcmRequest);
        Assert.Equal(HttpMethod.Post, fcmRequest.Method);
        Assert.Equal(SendUri, fcmRequest.RequestUri);
        Assert.Equal("Bearer", fcmRequest.Headers.Authorization!.Scheme);
        Assert.Equal(AccessToken, fcmRequest.Headers.Authorization.Parameter);

        using var doc = JsonDocument.Parse(fcmBody!);
        var message = doc.RootElement.GetProperty("message");
        Assert.Equal(DeviceToken, message.GetProperty("token").GetString());
        Assert.False(message.TryGetProperty("notification", out _));

        var data = message.GetProperty("data");
        Assert.Equal("Watch Party", data.GetProperty("title").GetString());
        Assert.Equal("Starts now", data.GetProperty("body").GetString());
        Assert.Equal("/party/42", data.GetProperty("route").GetString());
        Assert.Equal("party-42", data.GetProperty("tag").GetString());

        var android = message.GetProperty("android");
        Assert.Equal("HIGH", android.GetProperty("priority").GetString());
        Assert.Equal("86400s", android.GetProperty("ttl").GetString());
    }

    [Fact]
    public async Task SendAsync_NullDataFields_CoercedToEmptyStrings()
    {
        string? fcmBody = null;
        _http.Respond = async (request, ct) =>
        {
            if (request.RequestUri == TokenUri)
            {
                return TokenResponse();
            }

            fcmBody = await request.Content!.ReadAsStringAsync(ct);
            return FakeDiscordHttp.Json(HttpStatusCode.OK, "{}");
        };

        var result = await _transport.SendAsync(DeviceToken, null!, null!, null!, null!, Ct);

        Assert.Equal(PushResult.Sent, result);
        using var doc = JsonDocument.Parse(fcmBody!);
        var data = doc.RootElement.GetProperty("message").GetProperty("data");
        foreach (var field in new[] { "title", "body", "route", "tag" })
        {
            var prop = data.GetProperty(field);
            Assert.Equal(JsonValueKind.String, prop.ValueKind);
            Assert.Equal(string.Empty, prop.GetString());
        }
    }

    [Fact]
    public async Task SendAsync_401Then200_InvalidatesTokenAndRetriesOnce()
    {
        var oauthCalls = 0;
        var fcmCalls = 0;
        var authHeaders = new List<string?>();

        _http.Respond = (request, _) =>
        {
            if (request.RequestUri == TokenUri)
            {
                return Task.FromResult(TokenResponse($"tok-{Interlocked.Increment(ref oauthCalls)}"));
            }

            authHeaders.Add(request.Headers.Authorization?.ToString());
            var status = Interlocked.Increment(ref fcmCalls) == 1 ? HttpStatusCode.Unauthorized : HttpStatusCode.OK;
            return Task.FromResult(FakeDiscordHttp.Json(status, "{}"));
        };

        var result = await _transport.SendAsync(DeviceToken, "T", "B", "/r", "t", Ct);

        Assert.Equal(PushResult.Sent, result);
        Assert.Equal(2, oauthCalls);
        Assert.Equal(2, fcmCalls);
        Assert.Equal(new string?[] { "Bearer tok-1", "Bearer tok-2" }, authHeaders);
    }

    [Fact]
    public async Task SendAsync_401Twice_StopsAfterOneRetryAndReturnsFailed()
    {
        var oauthCalls = 0;
        var fcmCalls = 0;

        _http.Respond = (request, _) =>
        {
            if (request.RequestUri == TokenUri)
            {
                return Task.FromResult(TokenResponse($"tok-{Interlocked.Increment(ref oauthCalls)}"));
            }

            Interlocked.Increment(ref fcmCalls);
            return Task.FromResult(FakeDiscordHttp.Json(HttpStatusCode.Unauthorized, "{}"));
        };

        var result = await _transport.SendAsync(DeviceToken, "T", "B", "/r", "t", Ct);

        Assert.Equal(PushResult.Failed, result);
        Assert.Equal(2, oauthCalls);
        Assert.Equal(2, fcmCalls);
    }

    [Fact]
    public async Task SendAsync_404Unregistered_ReturnsGone()
    {
        const string errorJson = """
            {"error":{"code":404,"message":"Requested entity was not found.","status":"NOT_FOUND","details":[{"@type":"type.googleapis.com/google.firebase.fcm.v1.FcmError","errorCode":"UNREGISTERED"}]}}
            """;
        _http.Respond = (request, _) =>
            Task.FromResult(request.RequestUri == TokenUri ? TokenResponse() : FakeDiscordHttp.Json(HttpStatusCode.NotFound, errorJson));

        Assert.Equal(PushResult.Gone, await _transport.SendAsync(DeviceToken, "T", "B", "/r", "t", Ct));
    }

    [Theory]
    [InlineData("<html>Not Found</html>")]
    [InlineData("{\"error\":{\"code\":404,\"status\":\"NOT_FOUND\",\"message\":\"Project not found\"}}")]
    public async Task SendAsync_404WithoutUnregistered_ReturnsFailed(string body)
    {
        _http.Respond = (request, _) =>
            Task.FromResult(request.RequestUri == TokenUri ? TokenResponse() : new HttpResponseMessage(HttpStatusCode.NotFound) { Content = new StringContent(body) });

        Assert.Equal(PushResult.Failed, await _transport.SendAsync(DeviceToken, "T", "B", "/r", "t", Ct));
    }

    [Theory]
    [InlineData("{\"error\":{\"code\":400,\"status\":\"INVALID_ARGUMENT\",\"message\":\"bad\",\"details\":[{\"@type\":\"type.googleapis.com/google.firebase.fcm.v1.FcmError\",\"errorCode\":\"UNREGISTERED\"}]}}")]
    [InlineData("{\"error\":{\"code\":400,\"status\":\"INVALID_ARGUMENT\",\"message\":\"Invalid registration token\"}}")]
    [InlineData("{\"error\":{\"code\":400,\"status\":\"INVALID_ARGUMENT\",\"message\":\"The registration token is not a valid FCM registration token\"}}")]
    public async Task SendAsync_400RegistrationTokenError_ReturnsGone(string body)
    {
        _http.Respond = (request, _) =>
            Task.FromResult(request.RequestUri == TokenUri ? TokenResponse() : FakeDiscordHttp.Json(HttpStatusCode.BadRequest, body));

        Assert.Equal(PushResult.Gone, await _transport.SendAsync(DeviceToken, "T", "B", "/r", "t", Ct));
    }

    [Theory]
    [InlineData("{\"error\":{\"code\":400,\"status\":\"INVALID_ARGUMENT\",\"message\":\"Invalid value at 'message.data'\"}}")]
    [InlineData("not-json")]
    [InlineData("")]
    public async Task SendAsync_400GenericOrMalformed_ReturnsFailed(string body)
    {
        _http.Respond = (request, _) =>
            Task.FromResult(request.RequestUri == TokenUri ? TokenResponse() : new HttpResponseMessage(HttpStatusCode.BadRequest) { Content = new StringContent(body) });

        Assert.Equal(PushResult.Failed, await _transport.SendAsync(DeviceToken, "T", "B", "/r", "t", Ct));
    }

    [Fact]
    public async Task SendAsync_403SenderIdMismatch_LogsWarningWithoutSecretsAndReturnsFailed()
    {
        const string errorJson = """
            {"error":{"code":403,"status":"PERMISSION_DENIED","message":"SenderId mismatch","details":[{"@type":"type.googleapis.com/google.firebase.fcm.v1.FcmError","errorCode":"SENDER_ID_MISMATCH"}]}}
            """;
        _http.Respond = (request, _) =>
            Task.FromResult(request.RequestUri == TokenUri ? TokenResponse() : FakeDiscordHttp.Json(HttpStatusCode.Forbidden, errorJson));

        var result = await _transport.SendAsync(DeviceToken, "T", "B", "/r", "t", Ct);

        Assert.Equal(PushResult.Failed, result);
        Assert.Contains(_logger.Entries, e => e.Level == LogLevel.Warning);
        AssertNoSecretLogs();
    }

    [Theory]
    [InlineData(HttpStatusCode.InternalServerError)]
    [InlineData(HttpStatusCode.TooManyRequests)]
    public async Task SendAsync_500And429_ReturnFailedWithoutLoggingSecrets(HttpStatusCode status)
    {
        _http.Respond = (request, _) =>
            Task.FromResult(request.RequestUri == TokenUri ? TokenResponse() : FakeDiscordHttp.Json(status, "{}"));

        Assert.Equal(PushResult.Failed, await _transport.SendAsync(DeviceToken, "T", "B", "/r", "t", Ct));
        AssertNoSecretLogs();
    }

    [Fact]
    public async Task SendAsync_Timeout_ReturnsFailedWithoutLoggingSecrets()
    {
        _http.Respond = async (request, ct) =>
        {
            if (request.RequestUri == TokenUri)
            {
                return TokenResponse();
            }

            _time.Advance(FcmPushTransport.DefaultTimeout);
            await Task.Delay(Timeout.Infinite, ct);
            return FakeDiscordHttp.Json(HttpStatusCode.OK, "{}");
        };

        Assert.Equal(PushResult.Failed, await _transport.SendAsync(DeviceToken, "T", "B", "/r", "t", Ct));
        AssertNoSecretLogs();
    }

    [Fact]
    public async Task SendAsync_HttpRequestException_ReturnsFailedWithoutLoggingSecrets()
    {
        _http.Respond = (request, _) =>
        {
            if (request.RequestUri == TokenUri)
            {
                return Task.FromResult(TokenResponse());
            }

            throw new HttpRequestException($"Boom {DeviceToken} {AccessToken}");
        };

        Assert.Equal(PushResult.Failed, await _transport.SendAsync(DeviceToken, "T", "B", "/r", "t", Ct));
        AssertNoSecretLogs();
    }

    [Fact]
    public async Task SendAsync_CallerCancellationPropagates()
    {
        using var cts = new CancellationTokenSource();
        _http.Respond = async (request, ct) =>
        {
            if (request.RequestUri == TokenUri)
            {
                return TokenResponse();
            }

            await cts.CancelAsync();
            await Task.Delay(Timeout.Infinite, ct);
            return FakeDiscordHttp.Json(HttpStatusCode.OK, "{}");
        };

        await Assert.ThrowsAnyAsync<OperationCanceledException>(() => _transport.SendAsync(DeviceToken, "T", "B", "/r", "t", cts.Token));
    }

    [Fact]
    public async Task TheRegisteredClientDoesNotLogTokensOrSecrets()
    {
        var logs = new RecordingLogger<object>();
        var services = new ServiceCollection();
        services.AddLogging(b => b.SetMinimumLevel(LogLevel.Trace).AddProvider(new SharedLoggerProvider(logs)));
        FcmPushTransport.AddHttpClient(services);

        string? sentAssertion = null;
        _http.Respond = async (request, ct) =>
        {
            if (request.RequestUri == TokenUri)
            {
                sentAssertion = await request.Content!.ReadAsStringAsync(ct);
                return TokenResponse();
            }

            return FakeDiscordHttp.Json(HttpStatusCode.OK, "{}");
        };

        services.AddHttpClient(FcmPushTransport.HttpClientName).ConfigurePrimaryHttpMessageHandler(() => _http);
        using var provider = services.BuildServiceProvider();
        var factory = provider.GetRequiredService<IHttpClientFactory>();
        using var tokenProvider = new FcmTokenProvider(() => _config, factory, _time, _tokenLogger);
        var transport = new FcmPushTransport(tokenProvider, factory, _logger) { Time = _time };

        Assert.Equal(PushResult.Sent, await transport.SendAsync(DeviceToken, "T", "B", "/r", "t", Ct));
        Assert.NotNull(sentAssertion);

        Assert.DoesNotContain(logs.Entries, e => e.Message.Contains(AccessToken, StringComparison.Ordinal));
        Assert.DoesNotContain(logs.Entries, e => e.Message.Contains(DeviceToken, StringComparison.Ordinal));
        Assert.DoesNotContain(logs.Entries, e => e.Message.Contains("PRIVATE KEY", StringComparison.OrdinalIgnoreCase));
        Assert.DoesNotContain(logs.Entries, e => e.Message.Contains("private_key", StringComparison.OrdinalIgnoreCase));
        Assert.DoesNotContain(logs.Entries, e => e.Message.Contains("assertion", StringComparison.OrdinalIgnoreCase));
        Assert.DoesNotContain(logs.Entries, e => e.Message.Contains(sentAssertion, StringComparison.Ordinal));
        AssertNoSecretLogs("private_key", "assertion", sentAssertion);
    }

    private sealed class SharedLoggerProvider(ILogger logger) : ILoggerProvider
    {
        public ILogger CreateLogger(string categoryName) => logger;

        public void Dispose()
        {
        }
    }
}
