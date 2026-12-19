using Jellyfin.Data;
using Jellyfin.Database.Implementations.Entities;
using Jellyfin.Database.Implementations.Enums;
using Jellyfin.Plugin.WonderFlixWatchParty.Invites;
using MediaBrowser.Controller.Library;
using MediaBrowser.Controller.Session;
using MediaBrowser.Model.Configuration;
using MediaBrowser.Model.Users;
using Microsoft.Extensions.Logging;

namespace Jellyfin.Plugin.WonderFlixWatchParty.Server;

/// <summary>
/// Crea, abilita e disabilita gli utenti con IUserManager. Quando si copia un
/// modello, la policy viene applicata prima del cambio password così il
/// provider di autenticazione è già impostato.
/// </summary>
public sealed class JellyfinUserProvisioner(
    IUserManager userManager,
    ISessionManager sessionManager,
    ILogger<JellyfinUserProvisioner> logger) : IUserProvisioner
{
    // Quale ChangePassword usare si decide una volta sola (vedi PasswordChanging).
    private static readonly Func<object, User, string, Task>? Change = PasswordChanging.For(typeof(IUserManager));

    public bool UserExistsByName(string username) =>
        !string.IsNullOrWhiteSpace(username) && userManager.GetUserByName(username.Trim()) is not null;

    // Con un id vuoto UserManager lancia: l'utente non c'è e basta.
    public bool TemplateExists(Guid userId) =>
        userId != Guid.Empty && userManager.GetUserById(userId) is not null;

    public async Task<ProvisionResult> CreateUserAsync(
        string username,
        string password,
        Guid? templateUserId,
        CancellationToken cancellationToken)
    {
        cancellationToken.ThrowIfCancellationRequested();

        UserPolicy? templatePolicy = null;
        UserConfiguration? templateConfig = null;
        if (templateUserId is { } tid)
        {
            var templateUser = tid == Guid.Empty ? null : userManager.GetUserById(tid);
            var templateDto = templateUser is null ? null : userManager.GetUserDto(templateUser, null);
            if (templateDto?.Policy is null)
            {
                return ProvisionResult.Fail(ProvisionFailure.TemplateMissing);
            }

            templatePolicy = templateDto.Policy;
            templateConfig = templateDto.Configuration;
        }

        User created;
        try
        {
            created = await userManager.CreateUserAsync(username).ConfigureAwait(false);
        }
        catch (ArgumentException)
        {
            // GetUserByName lancia con un nome vuoto; qui non si fa trim così uno
            // spazio spurio rifiutato da Jellyfin resta InvalidUsername.
            var taken = !string.IsNullOrWhiteSpace(username) && userManager.GetUserByName(username) is not null;
            return ProvisionResult.Fail(taken ? ProvisionFailure.UsernameTaken : ProvisionFailure.InvalidUsername);
        }

        try
        {
            if (templatePolicy is not null)
            {
                templatePolicy.IsAdministrator = false;
                templatePolicy.IsDisabled = false;
                templatePolicy.InvalidLoginAttemptCount = 0;
                await userManager.UpdatePolicyAsync(created.Id, templatePolicy).ConfigureAwait(false);
                if (templateConfig is not null)
                {
                    await userManager.UpdateConfigurationAsync(created.Id, templateConfig).ConfigureAwait(false);
                }
            }

            var change = Change ?? throw new MissingMemberException(typeof(IUserManager).FullName, "ChangePassword");
            await change(userManager, created, password).ConfigureAwait(false);
        }
        catch
        {
            try
            {
                await userManager.DeleteUserAsync(created.Id).ConfigureAwait(false);
            }
            catch (Exception cleanupEx)
            {
                logger.LogError(
                    cleanupEx,
                    "Pulizia utente {UserId} fallita dopo errore di creazione",
                    created.Id.ToString("N"));
            }

            throw;
        }

        return ProvisionResult.Ok(created.Id);
    }

    public async Task<bool> SetUserEnabledAsync(Guid userId, bool enabled, CancellationToken cancellationToken)
    {
        cancellationToken.ThrowIfCancellationRequested();

        // Con un id vuoto UserManager lancia: l'utente non c'è e basta.
        var user = userId == Guid.Empty ? null : userManager.GetUserById(userId);
        if (user is null)
        {
            return false;
        }

        user.SetPermission(PermissionKind.IsDisabled, !enabled);
        if (enabled)
        {
            user.InvalidLoginAttemptCount = 0;
        }

        await userManager.UpdateUserAsync(user).ConfigureAwait(false);

        // L'utente è già stato disattivato: se la revoca delle sessioni fallisce
        // si scrive nel registro senza far sembrare fallito l'aggiornamento.
        if (!enabled)
        {
            try
            {
                await sessionManager.RevokeUserTokens(userId, string.Empty).ConfigureAwait(false);
            }
            catch (Exception ex)
            {
                logger.LogError(ex, "Utente {UserId} disattivato, ma sessioni non chiuse", userId.ToString("N"));
            }
        }

        return true;
    }
}
