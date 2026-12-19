namespace Jellyfin.Plugin.WonderFlixWatchParty.Account;

/// <summary>Un messaggio da mandare: l'oggetto (per le email) e il testo.</summary>
public sealed record AccountMessage(string Subject, string Text);

/// <summary>I testi dei messaggi del plugin (spec L §7.3), in italiano o in inglese.</summary>
public static class AccountMessages
{
    private static int Minutes => (int)CodeBook.Lifetime.TotalMinutes;

    /// <summary>"en" è inglese; tutto il resto, anche vuoto o sconosciuto, italiano.</summary>
    public static bool IsEnglish(string? language) =>
        string.Equals(language?.Trim(), "en", StringComparison.OrdinalIgnoreCase);

    public static AccountMessage Verify(string? language, string code) => IsEnglish(language)
        ? new(
            "WonderFlix — code",
            $"Your WonderFlix code to link this account is {code}. It expires in {Minutes} minutes. If you didn't ask for it, ignore this message.")
        : new(
            "WonderFlix — codice",
            $"Il tuo codice WonderFlix per collegare questo account è {code}. Scade tra {Minutes} minuti. Se non l'hai chiesto tu, ignora questo messaggio.");

    public static AccountMessage Recovery(string? language, string userName, string code) => IsEnglish(language)
        ? new(
            "WonderFlix — code",
            $"Your WonderFlix code to change the password of «{userName}» is {code}. It expires in {Minutes} minutes. If you didn't ask for it, ignore this message: the password doesn't change until the code is used.")
        : new(
            "WonderFlix — codice",
            $"Il tuo codice WonderFlix per cambiare la password di «{userName}» è {code}. Scade tra {Minutes} minuti. Se non l'hai chiesto tu, ignora questo messaggio: la password non cambia finché il codice non viene usato.");

    public static AccountMessage PasswordChanged(string? language, string userName) => IsEnglish(language)
        ? new(
            "WonderFlix — password changed",
            $"The WonderFlix password of «{userName}» has been changed. If it wasn't you, write to the administrator.")
        : new(
            "WonderFlix — password cambiata",
            $"La password WonderFlix di «{userName}» è stata cambiata. Se non sei stato tu, scrivi all'amministratore.");

    public static AccountMessage Test(string? language) => IsEnglish(language)
        ? new("WonderFlix — test", "Test message from WonderFlix: the channel works.")
        : new("WonderFlix — prova", "Messaggio di prova di WonderFlix: il canale funziona.");

    public static AccountMessage AccountExpiring(string? language, string userName, TimeSpan remaining)
    {
        var english = IsEnglish(language);
        var duration = FormatRemaining(english, remaining);
        return english
            ? new(
                "WonderFlix — account expiring soon",
                $"Your WonderFlix account «{userName}» expires in about {duration}. Contact the administrator if you need more time.")
            : new(
                "WonderFlix — account in scadenza",
                $"Il tuo account WonderFlix «{userName}» scade tra circa {duration}. Contatta l'amministratore se ti serve più tempo.");
    }

    public static AccountMessage AccountExpired(string? language, string userName) => IsEnglish(language)
        ? new(
            "WonderFlix — account expired",
            $"Your WonderFlix account «{userName}» has expired and has been disabled. Contact the administrator if you need access again.")
        : new(
            "WonderFlix — account scaduto",
            $"Il tuo account WonderFlix «{userName}» è scaduto ed è stato disattivato. Contatta l'amministratore se ti serve di nuovo l'accesso.");

    private static string FormatRemaining(bool english, TimeSpan remaining)
    {
        if (remaining <= TimeSpan.FromMinutes(1))
        {
            return english ? "1 minute" : "1 minuto";
        }

        if (remaining < TimeSpan.FromHours(1))
        {
            var minutes = (int)Math.Ceiling(remaining.TotalMinutes);
            if (minutes >= 60)
            {
                return english ? "1 hour" : "1 ora";
            }

            return english
                ? (minutes == 1 ? "1 minute" : $"{minutes} minutes")
                : (minutes == 1 ? "1 minuto" : $"{minutes} minuti");
        }

        if (remaining < TimeSpan.FromDays(1))
        {
            var hours = (int)Math.Ceiling(remaining.TotalHours);
            if (hours >= 24)
            {
                return english ? "1 day" : "1 giorno";
            }

            return english
                ? (hours == 1 ? "1 hour" : $"{hours} hours")
                : (hours == 1 ? "1 ora" : $"{hours} ore");
        }

        var days = (int)Math.Ceiling(remaining.TotalDays);
        return english
            ? (days == 1 ? "1 day" : $"{days} days")
            : (days == 1 ? "1 giorno" : $"{days} giorni");
    }
}
