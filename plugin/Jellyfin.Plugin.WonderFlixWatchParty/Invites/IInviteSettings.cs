namespace Jellyfin.Plugin.WonderFlixWatchParty.Invites;

/// <summary>Impostazioni degli inviti lette e salvate dalla configurazione del plugin.</summary>
public interface IInviteSettings
{
    /// <summary>Indirizzo pubblico dell'app per comporre i link d'invito (senza slash finale).</summary>
    string PublicUrl { get; }

    /// <summary>Id Jellyfin dell'utente modello predefinito; null se vuoto o non valido.</summary>
    Guid? DefaultTemplateUserId { get; }

    /// <summary>True se il valore grezzo in configurazione non è vuoto ma non è un GUID valido.</summary>
    bool HasInvalidDefaultTemplate { get; }

    /// <summary>Ore di anticipo per l'avviso di scadenza degli account temporanei (0..168).</summary>
    int ExpiryWarningHours { get; }

    /// <summary>Aggiorna e salva le impostazioni degli inviti.</summary>
    void Update(string publicUrl, Guid? defaultTemplateUserId, int expiryWarningHours);
}
