using System.Net;
using System.Net.Http.Headers;
using System.Text.Json;
using Microsoft.Extensions.DependencyInjection;
using Microsoft.Extensions.Logging;

namespace Jellyfin.Plugin.WonderFlixWatchParty.Push;

/// <summary>
/// Invia messaggi data-only ad alta priorità via Firebase Cloud Messaging HTTP v1.
/// Nel registro non finiscono mai il token FCM del dispositivo né l'access token OAuth2.
/// </summary>
public sealed class FcmPushTransport(
    FcmTokenProvider tokenProvider,
    IHttpClientFactory httpClientFactory,
    ILogger<FcmPushTransport> logger) : IFcmPushTransport
{
    /// <summary>Nome del client HTTP registrato nel DI.</summary>
    public const string HttpClientName = "WonderFlixFcm";

    /// <summary>Attesa massima di un invio.</summary>
    public static readonly TimeSpan DefaultTimeout = TimeSpan.FromSeconds(10);

    /// <summary>Il tempo su cui scade <see cref="DefaultTimeout"/>; i test lo fanno avanzare a mano.</summary>
    internal TimeProvider Time { get; init; } = TimeProvider.System;

    public bool IsConfigured => tokenProvider.TryGetAccount(out _);

    public async Task<PushResult> SendAsync(string token, string title, string body, string route, string tag, CancellationToken ct)
    {
        if (string.IsNullOrWhiteSpace(token) || !tokenProvider.TryGetAccount(out var account))
        {
            return PushResult.Failed;
        }

        var accessToken = await tokenProvider.GetAccessTokenAsync(ct).ConfigureAwait(false);
        if (string.IsNullOrEmpty(accessToken))
        {
            return PushResult.Failed;
        }

        var url = $"https://fcm.googleapis.com/v1/projects/{account.ProjectId}/messages:send";
        var payload = JsonSerializer.SerializeToUtf8Bytes(new
        {
            message = new
            {
                token,
                data = new
                {
                    title = title ?? string.Empty,
                    body = body ?? string.Empty,
                    route = route ?? string.Empty,
                    tag = tag ?? string.Empty,
                },
                android = new
                {
                    priority = "HIGH",
                    ttl = "86400s",
                },
            },
        });

        var first = await SendOnceAsync(url, payload, accessToken, ct).ConfigureAwait(false);
        if (first != AttemptOutcome.Unauthorized)
        {
            return ToPushResult(first);
        }

        tokenProvider.Invalidate();
        var refreshed = await tokenProvider.GetAccessTokenAsync(ct).ConfigureAwait(false);
        if (string.IsNullOrEmpty(refreshed))
        {
            return PushResult.Failed;
        }

        var second = await SendOnceAsync(url, payload, refreshed, ct).ConfigureAwait(false);
        if (second == AttemptOutcome.Unauthorized)
        {
            logger.LogWarning("Push FCM: 401 anche dopo il rinnovo del token OAuth2");
        }

        return ToPushResult(second);
    }

    /// <summary>
    /// Registra il client HTTP: senza redirect e senza i registri automatici del client,
    /// per evitare che header o corpi con token finiscano nei log.
    /// </summary>
    internal static void AddHttpClient(IServiceCollection services) =>
        services.AddHttpClient(HttpClientName)
            .ConfigurePrimaryHttpMessageHandler(() => new SocketsHttpHandler { AllowAutoRedirect = false })
            .RemoveAllLoggers();

    private async Task<AttemptOutcome> SendOnceAsync(string url, byte[] payload, string accessToken, CancellationToken ct)
    {
        using var deadline = new CancellationTokenSource(DefaultTimeout, Time);
        using var budget = CancellationTokenSource.CreateLinkedTokenSource(deadline.Token, ct);
        try
        {
            using var request = new HttpRequestMessage(HttpMethod.Post, url)
            {
                Content = new ByteArrayContent(payload),
            };
            request.Headers.Authorization = new AuthenticationHeaderValue("Bearer", accessToken);
            request.Content.Headers.ContentType = new MediaTypeHeaderValue("application/json") { CharSet = "utf-8" };

            using var response = await httpClientFactory.CreateClient(HttpClientName)
                .SendAsync(request, budget.Token)
                .ConfigureAwait(false);
            if (response.IsSuccessStatusCode)
            {
                return AttemptOutcome.Sent;
            }

            if (response.StatusCode == HttpStatusCode.Unauthorized)
            {
                return AttemptOutcome.Unauthorized;
            }

            var status = response.StatusCode;
            var responseBody = status is HttpStatusCode.NotFound or HttpStatusCode.BadRequest or HttpStatusCode.Forbidden
                ? await response.Content.ReadAsStringAsync(budget.Token).ConfigureAwait(false)
                : string.Empty;

            if (IsInvalidRegistrationToken(status, responseBody))
            {
                logger.LogInformation("Push FCM: token non più registrato ({Status})", (int)status);
                return AttemptOutcome.Gone;
            }

            if (status == HttpStatusCode.Forbidden && IsSenderIdMismatch(responseBody))
            {
                logger.LogWarning("Push FCM rifiutato (403 SENDER_ID_MISMATCH): verifica che il service account appartenga al progetto Firebase dell'app");
                return AttemptOutcome.Failed;
            }

            logger.LogInformation("Push FCM non riuscito: {Status}", (int)status);
            return AttemptOutcome.Failed;
        }
        catch (OperationCanceledException) when (!ct.IsCancellationRequested)
        {
            logger.LogWarning("Push FCM: nessuna risposta in {Timeout}", DefaultTimeout);
            return AttemptOutcome.Failed;
        }
        catch (Exception ex) when (ex is HttpRequestException or InvalidOperationException or FormatException)
        {
            logger.LogWarning("Push FCM non riuscito: {Error}", ex.GetType().Name);
            return AttemptOutcome.Failed;
        }
    }

    private static PushResult ToPushResult(AttemptOutcome outcome) => outcome switch
    {
        AttemptOutcome.Sent => PushResult.Sent,
        AttemptOutcome.Gone => PushResult.Gone,
        _ => PushResult.Failed,
    };

    private static bool IsInvalidRegistrationToken(HttpStatusCode status, string responseBody)
    {
        if (status is not (HttpStatusCode.NotFound or HttpStatusCode.BadRequest)
            || string.IsNullOrWhiteSpace(responseBody))
        {
            return false;
        }

        try
        {
            using var doc = JsonDocument.Parse(responseBody);
            if (!doc.RootElement.TryGetProperty("error", out var error) || error.ValueKind != JsonValueKind.Object)
            {
                return false;
            }

            if (HasErrorCode(error, "UNREGISTERED")
                || (error.TryGetProperty("status", out var statusEl)
                    && statusEl.ValueKind == JsonValueKind.String
                    && string.Equals(statusEl.GetString(), "UNREGISTERED", StringComparison.OrdinalIgnoreCase)))
            {
                return true;
            }

            if (error.TryGetProperty("message", out var messageEl) && messageEl.ValueKind == JsonValueKind.String)
            {
                var message = messageEl.GetString() ?? string.Empty;
                if (message.Contains("UNREGISTERED", StringComparison.OrdinalIgnoreCase))
                {
                    return true;
                }

                if (status == HttpStatusCode.BadRequest
                    && (message.Contains("invalid registration token", StringComparison.OrdinalIgnoreCase)
                        || message.Contains("not a valid fcm registration token", StringComparison.OrdinalIgnoreCase)))
                {
                    return true;
                }
            }

            return false;
        }
        catch (JsonException)
        {
            return false;
        }
    }

    private static bool IsSenderIdMismatch(string responseBody)
    {
        if (string.IsNullOrWhiteSpace(responseBody))
        {
            return false;
        }

        try
        {
            using var doc = JsonDocument.Parse(responseBody);
            if (!doc.RootElement.TryGetProperty("error", out var error) || error.ValueKind != JsonValueKind.Object)
            {
                return false;
            }

            return HasErrorCode(error, "SENDER_ID_MISMATCH")
                || (error.TryGetProperty("message", out var msg)
                    && msg.ValueKind == JsonValueKind.String
                    && (msg.GetString() ?? string.Empty).Contains("SENDER_ID_MISMATCH", StringComparison.OrdinalIgnoreCase));
        }
        catch (JsonException)
        {
            return false;
        }
    }

    private static bool HasErrorCode(JsonElement error, string code)
    {
        if (!error.TryGetProperty("details", out var details) || details.ValueKind != JsonValueKind.Array)
        {
            return false;
        }

        foreach (var detail in details.EnumerateArray())
        {
            if (detail.ValueKind == JsonValueKind.Object
                && detail.TryGetProperty("errorCode", out var errorCode)
                && errorCode.ValueKind == JsonValueKind.String
                && string.Equals(errorCode.GetString(), code, StringComparison.OrdinalIgnoreCase))
            {
                return true;
            }
        }

        return false;
    }

    private enum AttemptOutcome
    {
        Sent,
        Gone,
        Failed,
        Unauthorized,
    }
}
