using System.Diagnostics.CodeAnalysis;
using System.Security.Cryptography;
using System.Text.Json;
using System.Text.RegularExpressions;

namespace Jellyfin.Plugin.WonderFlixWatchParty.Push;

/// <summary>
/// Credenziali minime di un service account Firebase Cloud Messaging estratte dal JSON
/// caricato in configurazione. L'endpoint OAuth2 resta sempre codificato in
/// <see cref="FcmTokenProvider.TokenEndpoint"/>: <c>token_uri</c> dal JSON viene ignorato.
/// </summary>
public sealed partial class FcmServiceAccount
{
    private FcmServiceAccount(string projectId, string clientEmail, string privateKeyPem)
    {
        ProjectId = projectId;
        ClientEmail = clientEmail;
        PrivateKeyPem = privateKeyPem;
    }

    public string ProjectId { get; }

    public string ClientEmail { get; }

    public string PrivateKeyPem { get; }

    /// <summary>Analizza e valida il JSON del service account; rifiuta progetti o chiavi non validi.</summary>
    public static bool TryParse(string? json, [NotNullWhen(true)] out FcmServiceAccount? account)
    {
        account = null;
        if (string.IsNullOrWhiteSpace(json))
        {
            return false;
        }

        try
        {
            using var doc = JsonDocument.Parse(json);
            if (doc.RootElement.ValueKind != JsonValueKind.Object)
            {
                return false;
            }

            if (!TryGetNonEmptyString(doc.RootElement, "project_id", out var projectId)
                || !ProjectIdPattern().IsMatch(projectId)
                || !TryGetNonEmptyString(doc.RootElement, "client_email", out var clientEmail)
                || !TryGetNonEmptyString(doc.RootElement, "private_key", out var privateKeyPem))
            {
                return false;
            }

            using var rsa = RSA.Create();
            rsa.ImportFromPem(privateKeyPem);

            account = new FcmServiceAccount(projectId, clientEmail, privateKeyPem);
            return true;
        }
        catch (Exception ex) when (ex is JsonException or CryptographicException or ArgumentException)
        {
            return false;
        }
    }

    /// <summary>Non espone mai la chiave privata in log o debugger.</summary>
    public override string ToString() => $"FcmServiceAccount({ProjectId})";

    private static bool TryGetNonEmptyString(JsonElement root, string name, [NotNullWhen(true)] out string? value)
    {
        value = null;
        if (!root.TryGetProperty(name, out var element) || element.ValueKind != JsonValueKind.String)
        {
            return false;
        }

        var text = element.GetString();
        if (string.IsNullOrWhiteSpace(text))
        {
            return false;
        }

        value = text;
        return true;
    }

    [GeneratedRegex(@"\A[a-z0-9-]+\z", RegexOptions.CultureInvariant)]
    private static partial Regex ProjectIdPattern();
}
