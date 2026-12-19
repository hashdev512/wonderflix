using Jellyfin.Plugin.WonderFlixWatchParty.Account;
using Xunit;

namespace Jellyfin.Plugin.WonderFlixWatchParty.Tests;

public class AccountMessagesTests
{
    [Theory]
    [InlineData(null)]
    [InlineData("")]
    [InlineData("it")]
    [InlineData("de")]
    [InlineData("english")]
    public void ItalianUnlessEnglish(string? language)
    {
        var message = AccountMessages.Verify(language, "012345");

        Assert.Equal("WonderFlix — codice", message.Subject);
        Assert.Contains("012345", message.Text);
        Assert.Contains("Scade tra 10 minuti", message.Text);
    }

    [Theory]
    [InlineData("en")]
    [InlineData(" EN ")]
    public void English(string language)
    {
        var message = AccountMessages.Verify(language, "012345");

        Assert.Equal("WonderFlix — code", message.Subject);
        Assert.Contains("012345", message.Text);
        Assert.Contains("expires in 10 minutes", message.Text);
    }

    [Fact]
    public void RecoveryNamesTheUserAndSaysThePasswordStays()
    {
        var italian = AccountMessages.Recovery("it", "Mario", "654321");
        Assert.Contains("«Mario»", italian.Text);
        Assert.Contains("654321", italian.Text);
        Assert.Contains("la password non cambia", italian.Text);

        var english = AccountMessages.Recovery("en", "Mario", "654321");
        Assert.Contains("«Mario»", english.Text);
        Assert.Contains("the password doesn't change", english.Text);
    }

    [Fact]
    public void PasswordChangedAndTest()
    {
        Assert.Equal("WonderFlix — password cambiata", AccountMessages.PasswordChanged("it", "Mario").Subject);
        Assert.Contains("«Mario»", AccountMessages.PasswordChanged("en", "Mario").Text);
        Assert.Equal("WonderFlix — prova", AccountMessages.Test(null).Subject);
        Assert.Equal("WonderFlix — test", AccountMessages.Test("en").Subject);
    }

    [Theory]
    [InlineData("it", 0, "1 minuto")]
    [InlineData("it", 30, "1 minuto")]
    [InlineData("it", 61, "2 minuti")]
    [InlineData("it", 3570, "1 ora")]
    [InlineData("it", 3600, "1 ora")]
    [InlineData("it", 3660, "2 ore")]
    [InlineData("it", 84600, "1 giorno")]
    [InlineData("it", 86400, "1 giorno")]
    [InlineData("it", 90000, "2 giorni")]
    [InlineData("en", 0, "1 minute")]
    [InlineData("en", 30, "1 minute")]
    [InlineData("en", 61, "2 minutes")]
    [InlineData("en", 3570, "1 hour")]
    [InlineData("en", 3600, "1 hour")]
    [InlineData("en", 3660, "2 hours")]
    [InlineData("en", 84600, "1 day")]
    [InlineData("en", 86400, "1 day")]
    [InlineData("en", 90000, "2 days")]
    public void AccountExpiringFormatsDurationInItalianAndEnglish(string language, int seconds, string expectedDuration)
    {
        var message = AccountMessages.AccountExpiring(language, "Giulia", TimeSpan.FromSeconds(seconds));

        Assert.Equal(
            language == "en" ? "WonderFlix — account expiring soon" : "WonderFlix — account in scadenza",
            message.Subject);
        Assert.Contains("«Giulia»", message.Text);
        Assert.Contains(expectedDuration, message.Text);
    }

    [Fact]
    public void AccountExpiredInItalianAndEnglish()
    {
        var italian = AccountMessages.AccountExpired("it", "Giulia");
        Assert.Equal("WonderFlix — account scaduto", italian.Subject);
        Assert.Contains("«Giulia»", italian.Text);
        Assert.Contains("disattivato", italian.Text);

        var english = AccountMessages.AccountExpired("en", "Giulia");
        Assert.Equal("WonderFlix — account expired", english.Subject);
        Assert.Contains("«Giulia»", english.Text);
        Assert.Contains("disabled", english.Text);
    }
}
