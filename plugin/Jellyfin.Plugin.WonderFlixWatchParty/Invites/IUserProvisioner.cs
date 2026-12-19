namespace Jellyfin.Plugin.WonderFlixWatchParty.Invites;

/// <summary>Esito tipizzato di un tentativo di creazione utente fallito.</summary>
public enum ProvisionFailure
{
    UsernameTaken,
    InvalidUsername,
    TemplateMissing,
}

/// <summary>Risultato della creazione di un utente Jellyfin.</summary>
public sealed record ProvisionResult(Guid? UserId, ProvisionFailure? Failure)
{
    /// <summary>Creazione riuscita con l'id del nuovo utente.</summary>
    public static ProvisionResult Ok(Guid userId) => new(userId, null);

    /// <summary>Creazione rifiutata per una causa prevista.</summary>
    public static ProvisionResult Fail(ProvisionFailure failure) => new(null, failure);
}

/// <summary>Operazioni sugli utenti Jellyfin richieste dalla gestione degli inviti.</summary>
public interface IUserProvisioner
{
    /// <summary>Vero se esiste già un utente con quel nome.</summary>
    bool UserExistsByName(string username);

    /// <summary>Vero se l'utente modello esiste.</summary>
    bool TemplateExists(Guid userId);

    /// <summary>
    /// Crea un utente Jellyfin con la password data, copiando permessi e
    /// configurazione dall'eventuale utente modello.
    /// </summary>
    Task<ProvisionResult> CreateUserAsync(
        string username,
        string password,
        Guid? templateUserId,
        CancellationToken cancellationToken);

    /// <summary>
    /// Attiva o disattiva un utente. Torna false se l'utente non esiste.
    /// </summary>
    Task<bool> SetUserEnabledAsync(Guid userId, bool enabled, CancellationToken cancellationToken);
}
