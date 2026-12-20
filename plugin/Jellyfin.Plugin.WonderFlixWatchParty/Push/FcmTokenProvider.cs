using System.Diagnostics.CodeAnalysis;
using System.Security.Cryptography;
using System.Text;
using System.Text.Json;
using Jellyfin.Plugin.WonderFlixWatchParty.Configuration;
using Microsoft.Extensions.Logging;

namespace Jellyfin.Plugin.WonderFlixWatchParty.Push;

/// <summary>
/// Ottiene e mette in cache il token OAuth2 Bearer per Firebase Cloud Messaging HTTP v1
/// firmando localmente un JWT RS256 con la chiave del service account.
/// Nel registro non finiscono mai chiave privata, asserzione JWT o access token.
/// </summary>
public sealed class FcmTokenProvider(
    Func<PluginConfiguration?> config,
    IHttpClientFactory httpClientFactory,
    TimeProvider time,
    ILogger<FcmTokenProvider> logger) : IDisposable
{
    /// <summary>Endpoint OAuth2 fisso di Google (non letto dal JSON caricato).</summary>
    public const string TokenEndpoint = "https://oauth2.googleapis.com/token";

    /// <summary>Ambito richiesto per inviare messaggi tramite FCM HTTP v1.</summary>
    public const string Scope = "https://www.googleapis.com/auth/firebase.messaging";

    /// <summary>Margine di rinnovo anticipato rispetto alla scadenza del token.</summary>
    public static readonly TimeSpan RefreshMargin = TimeSpan.FromMinutes(5);

    /// <summary>Attesa massima per lo scambio del token OAuth2.</summary>
    public static readonly TimeSpan DefaultTimeout = TimeSpan.FromSeconds(10);

    private static readonly TimeSpan JwtLifetime = TimeSpan.FromSeconds(3600);
    private static readonly TimeSpan MaxTokenLifetime = TimeSpan.FromDays(1);
    private static readonly string JwtHeader = Base64Url.Encode(Encoding.UTF8.GetBytes("""{"alg":"RS256","typ":"JWT"}"""));

    private readonly SemaphoreSlim _gate = new(1, 1);
    private readonly Lock _stateLock = new();
    private string? _cachedJson;
    private string? _cachedToken;
    private DateTimeOffset _expiresAt = DateTimeOffset.MinValue;
    private long _generation;

    /// <summary>Legge e valida il service account dalla configurazione corrente.</summary>
    public bool TryGetAccount([NotNullWhen(true)] out FcmServiceAccount? account) =>
        FcmServiceAccount.TryParse(config()?.FcmServiceAccountJson, out account);

    /// <summary>Restituisce un access token valido, rinnovandolo quando manca, è vicino alla scadenza o cambia il JSON.</summary>
    public async Task<string?> GetAccessTokenAsync(CancellationToken ct)
    {
        var raw = config()?.FcmServiceAccountJson;
        if (!FcmServiceAccount.TryParse(raw, out _))
        {
            return null;
        }

        if (TryGetCachedToken(raw, time.GetUtcNow(), out var cached))
        {
            return cached;
        }

        await _gate.WaitAsync(ct).ConfigureAwait(false);
        try
        {
            // Rilegge dopo l'attesa: un altro chiamante potrebbe aver già rinnovato o la config potrebbe essere cambiata.
            raw = config()?.FcmServiceAccountJson;
            if (!FcmServiceAccount.TryParse(raw, out var account))
            {
                return null;
            }

            var now = time.GetUtcNow();
            long generation;
            lock (_stateLock)
            {
                if (IsCacheValidLocked(raw, now))
                {
                    return _cachedToken;
                }

                generation = _generation;
            }

            var assertion = CreateJwtAssertion(account, now);
            var exchanged = await ExchangeJwtAsync(assertion, ct).ConfigureAwait(false);
            if (exchanged is null)
            {
                return null;
            }

            lock (_stateLock)
            {
                // Se Invalidate() è stato chiamato durante il refresh, non memorizza un token potenzialmente già revocato.
                if (_generation == generation)
                {
                    _cachedJson = raw;
                    _cachedToken = exchanged.Value.Token;
                    _expiresAt = now + exchanged.Value.Lifetime;
                }
            }

            return exchanged.Value.Token;
        }
        catch (OperationCanceledException) when (!ct.IsCancellationRequested)
        {
            logger.LogWarning("Scambio token FCM OAuth2 scaduto dopo {Timeout}", DefaultTimeout);
            return null;
        }
        catch (Exception ex) when (ex is HttpRequestException or InvalidOperationException or JsonException or CryptographicException or ArgumentException)
        {
            logger.LogWarning("Scambio token FCM OAuth2 non riuscito: {Error}", ex.GetType().Name);
            return null;
        }
        finally
        {
            _gate.Release();
        }
    }

    /// <summary>Svuota la cache del token (es. dopo un HTTP 401 da FCM).</summary>
    public void Invalidate()
    {
        lock (_stateLock)
        {
            _generation++;
            _cachedJson = null;
            _cachedToken = null;
            _expiresAt = DateTimeOffset.MinValue;
        }
    }

    public void Dispose() => _gate.Dispose();

    private bool TryGetCachedToken(string? raw, DateTimeOffset now, [NotNullWhen(true)] out string? token)
    {
        lock (_stateLock)
        {
            if (IsCacheValidLocked(raw, now))
            {
                token = _cachedToken!;
                return true;
            }

            token = null;
            return false;
        }
    }

    private bool IsCacheValidLocked(string? raw, DateTimeOffset now) =>
        _cachedToken is not null
        && string.Equals(_cachedJson, raw, StringComparison.Ordinal)
        && now < _expiresAt - RefreshMargin;

    private static string CreateJwtAssertion(FcmServiceAccount account, DateTimeOffset now)
    {
        var iat = now.ToUnixTimeSeconds();
        var claims = new
        {
            iss = account.ClientEmail,
            scope = Scope,
            aud = TokenEndpoint,
            iat,
            exp = now.Add(JwtLifetime).ToUnixTimeSeconds(),
        };
        var signingInput = JwtHeader + "." + Base64Url.Encode(JsonSerializer.SerializeToUtf8Bytes(claims));

        using var rsa = RSA.Create();
        rsa.ImportFromPem(account.PrivateKeyPem);
        var signature = rsa.SignData(
            Encoding.ASCII.GetBytes(signingInput),
            HashAlgorithmName.SHA256,
            RSASignaturePadding.Pkcs1);
        return signingInput + "." + Base64Url.Encode(signature);
    }

    private async Task<(string Token, TimeSpan Lifetime)?> ExchangeJwtAsync(string assertion, CancellationToken ct)
    {
        using var deadline = new CancellationTokenSource(DefaultTimeout, time);
        using var budget = CancellationTokenSource.CreateLinkedTokenSource(deadline.Token, ct);
        using var request = new HttpRequestMessage(HttpMethod.Post, TokenEndpoint)
        {
            Content = new FormUrlEncodedContent(
            [
                new("grant_type", "urn:ietf:params:oauth:grant-type:jwt-bearer"),
                new("assertion", assertion),
            ]),
        };

        using var response = await httpClientFactory.CreateClient(FcmPushTransport.HttpClientName)
            .SendAsync(request, budget.Token)
            .ConfigureAwait(false);
        if (!response.IsSuccessStatusCode)
        {
            logger.LogWarning("Scambio token FCM OAuth2 rifiutato: {Status}", (int)response.StatusCode);
            return null;
        }

        var body = await response.Content.ReadAsStringAsync(budget.Token).ConfigureAwait(false);
        using var doc = JsonDocument.Parse(body);
        if (doc.RootElement.ValueKind != JsonValueKind.Object
            || !doc.RootElement.TryGetProperty("access_token", out var tokenElement)
            || tokenElement.ValueKind != JsonValueKind.String)
        {
            logger.LogWarning("Risposta token FCM OAuth2 priva di access_token valido");
            return null;
        }

        var token = tokenElement.GetString();
        if (string.IsNullOrWhiteSpace(token))
        {
            logger.LogWarning("Risposta token FCM OAuth2 con access_token vuoto");
            return null;
        }

        var lifetime = JwtLifetime;
        if (doc.RootElement.TryGetProperty("expires_in", out var expiresElement)
            && expiresElement.ValueKind == JsonValueKind.Number
            && expiresElement.TryGetDouble(out var seconds)
            && double.IsFinite(seconds)
            && seconds > 0)
        {
            lifetime = TimeSpan.FromSeconds(Math.Min(seconds, MaxTokenLifetime.TotalSeconds));
        }

        return (token, lifetime);
    }
}
