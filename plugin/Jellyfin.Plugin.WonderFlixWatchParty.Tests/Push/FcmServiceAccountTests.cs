using System.Security.Cryptography;
using System.Text.Json;
using Jellyfin.Plugin.WonderFlixWatchParty.Push;
using Xunit;

namespace Jellyfin.Plugin.WonderFlixWatchParty.Tests;

public class FcmServiceAccountTests
{
    private const string ValidProjectId = "wonderflix-123";
    private const string ValidEmail = "fcm@wonderflix-123.iam.gserviceaccount.com";

    private static string CreateRsaPem()
    {
        using var rsa = RSA.Create(2048);
        return rsa.ExportPkcs8PrivateKeyPem();
    }

    private static string CreateEcdsaP256Pem()
    {
        using var ecdsa = ECDsa.Create(ECCurve.NamedCurves.nistP256);
        return ecdsa.ExportPkcs8PrivateKeyPem();
    }

    private static string ValidJson(string? privateKeyPem = null, string projectId = ValidProjectId, string clientEmail = ValidEmail, string? tokenUri = null)
    {
        var payload = new Dictionary<string, object?>
        {
            ["project_id"] = projectId,
            ["client_email"] = clientEmail,
            ["private_key"] = privateKeyPem ?? CreateRsaPem(),
        };
        if (tokenUri is not null)
        {
            payload["token_uri"] = tokenUri;
        }

        return JsonSerializer.Serialize(payload);
    }

    [Fact]
    public void TryParse_ValidAccount_ParsesFieldsAndIgnoresTokenUri()
    {
        var pem = CreateRsaPem();
        var json = ValidJson(pem, tokenUri: "https://evil.example/token");

        var ok = FcmServiceAccount.TryParse(json, out var account);

        Assert.True(ok);
        Assert.NotNull(account);
        Assert.Equal(ValidProjectId, account.ProjectId);
        Assert.Equal(ValidEmail, account.ClientEmail);
        Assert.Equal(pem, account.PrivateKeyPem);
    }

    [Theory]
    [InlineData(null)]
    [InlineData("")]
    [InlineData("   ")]
    [InlineData("{not json")]
    [InlineData("[]")]
    [InlineData("\"hello\"")]
    [InlineData("123")]
    [InlineData("true")]
    [InlineData("null")]
    public void TryParse_NullEmptyInvalidOrNonObjectJson_ReturnsFalse(string? json)
    {
        var ok = FcmServiceAccount.TryParse(json, out var account);

        Assert.False(ok);
        Assert.Null(account);
    }

    [Theory]
    [InlineData("")]
    [InlineData("   ")]
    [InlineData("MyProject")]
    [InlineData("my_project")]
    [InlineData("my project")]
    [InlineData("a/b")]
    [InlineData("a?b=1")]
    [InlineData("a#b")]
    [InlineData("my-project\n")]
    [InlineData("my.project")]
    public void TryParse_InvalidProjectId_ReturnsFalse(string projectId)
    {
        var ok = FcmServiceAccount.TryParse(ValidJson(projectId: projectId), out var account);

        Assert.False(ok);
        Assert.Null(account);
    }

    [Fact]
    public void TryParse_MissingOrNonStringProjectId_ReturnsFalse()
    {
        var pem = CreateRsaPem();
        var missing = JsonSerializer.Serialize(new { client_email = ValidEmail, private_key = pem });
        var number = JsonSerializer.Serialize(new { project_id = 12345, client_email = ValidEmail, private_key = pem });
        var boolean = JsonSerializer.Serialize(new { project_id = true, client_email = ValidEmail, private_key = pem });
        var nullValue = JsonSerializer.Serialize(new { project_id = (string?)null, client_email = ValidEmail, private_key = pem });

        Assert.False(FcmServiceAccount.TryParse(missing, out _));
        Assert.False(FcmServiceAccount.TryParse(number, out _));
        Assert.False(FcmServiceAccount.TryParse(boolean, out _));
        Assert.False(FcmServiceAccount.TryParse(nullValue, out _));
    }

    [Theory]
    [InlineData("")]
    [InlineData("   ")]
    public void TryParse_EmptyOrWhitespaceClientEmail_ReturnsFalse(string clientEmail)
    {
        var ok = FcmServiceAccount.TryParse(ValidJson(clientEmail: clientEmail), out var account);

        Assert.False(ok);
        Assert.Null(account);
    }

    [Fact]
    public void TryParse_MissingOrNonStringClientEmail_ReturnsFalse()
    {
        var pem = CreateRsaPem();
        var missing = JsonSerializer.Serialize(new { project_id = ValidProjectId, private_key = pem });
        var number = JsonSerializer.Serialize(new { project_id = ValidProjectId, client_email = 42, private_key = pem });
        var array = JsonSerializer.Serialize(new { project_id = ValidProjectId, client_email = new[] { ValidEmail }, private_key = pem });
        var nullValue = JsonSerializer.Serialize(new { project_id = ValidProjectId, client_email = (string?)null, private_key = pem });

        Assert.False(FcmServiceAccount.TryParse(missing, out _));
        Assert.False(FcmServiceAccount.TryParse(number, out _));
        Assert.False(FcmServiceAccount.TryParse(array, out _));
        Assert.False(FcmServiceAccount.TryParse(nullValue, out _));
    }

    [Fact]
    public void TryParse_MissingEmptyOrNonStringPrivateKey_ReturnsFalse()
    {
        var missing = JsonSerializer.Serialize(new { project_id = ValidProjectId, client_email = ValidEmail });
        var empty = ValidJson(privateKeyPem: string.Empty);
        var whitespace = ValidJson(privateKeyPem: "   ");
        var number = JsonSerializer.Serialize(new { project_id = ValidProjectId, client_email = ValidEmail, private_key = 99 });
        var nullValue = JsonSerializer.Serialize(new { project_id = ValidProjectId, client_email = ValidEmail, private_key = (string?)null });

        Assert.False(FcmServiceAccount.TryParse(missing, out _));
        Assert.False(FcmServiceAccount.TryParse(empty, out _));
        Assert.False(FcmServiceAccount.TryParse(whitespace, out _));
        Assert.False(FcmServiceAccount.TryParse(number, out _));
        Assert.False(FcmServiceAccount.TryParse(nullValue, out _));
    }

    [Fact]
    public void TryParse_InvalidOrNonRsaPrivateKey_ReturnsFalse()
    {
        var pem = CreateRsaPem();
        var ecdsaPem = CreateEcdsaP256Pem();

        Assert.False(FcmServiceAccount.TryParse(ValidJson(privateKeyPem: "not-a-private-key"), out _));
        Assert.False(FcmServiceAccount.TryParse(ValidJson(privateKeyPem: pem[..40]), out _));
        Assert.False(FcmServiceAccount.TryParse(ValidJson(privateKeyPem: ecdsaPem), out _));
    }

    [Fact]
    public void ToString_DoesNotLeakPrivateKey()
    {
        var pem = CreateRsaPem();
        Assert.True(FcmServiceAccount.TryParse(ValidJson(pem), out var account));
        Assert.NotNull(account);

        var text = account.ToString()!;

        Assert.DoesNotContain("PRIVATE KEY", text, StringComparison.OrdinalIgnoreCase);
        Assert.DoesNotContain(pem, text, StringComparison.Ordinal);
    }
}
