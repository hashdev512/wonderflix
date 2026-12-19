using System.Net.Mime;
using Jellyfin.Plugin.WonderFlixWatchParty.Invites;
using Jellyfin.Plugin.WonderFlixWatchParty.Protocol;
using MediaBrowser.Common.Api;
using MediaBrowser.Controller.Net;
using Microsoft.AspNetCore.Authorization;
using Microsoft.AspNetCore.Http;
using Microsoft.AspNetCore.Mvc;

namespace Jellyfin.Plugin.WonderFlixWatchParty.Api;

/// <summary>
/// Gestione degli inviti e della scadenza/abilitazione utenti riservata agli admin.
/// Gli id nella rotta sono stringhe: un id non valido o sconosciuto è sempre 400, mai 404.
/// </summary>
[ApiController]
[Route("WonderFlixWatchParty/Invites/Admin")]
[Authorize(Policy = Policies.RequiresElevation)]
[Produces(MediaTypeNames.Application.Json)]
public class InvitesAdminController(
    IAuthorizationContext authorizationContext,
    InviteService invites) : ControllerBase
{
    [HttpGet("")]
    public ActionResult<AdminInvitesOverviewDto> GetOverview() => invites.Overview();

    /// <summary>Crea un nuovo link d'invito; 201.</summary>
    [HttpPost("")]
    public async Task<ActionResult<AdminInviteDto>> Create([FromBody] CreateInviteRequest? request)
    {
        var result = invites.Create(request, await CallerAsync().ConfigureAwait(false));
        return result.Error is { } error
            ? InviteErrors.Result(error)
            : StatusCode(StatusCodes.Status201Created, result.Value!);
    }

    /// <summary>Aggiorna un invito esistente; 200.</summary>
    [HttpPut("{inviteId}")]
    public async Task<ActionResult<AdminInviteDto>> Update(
        [FromRoute] string inviteId,
        [FromBody] UpdateInviteRequest? request)
    {
        if (!Guid.TryParse(inviteId, out var id))
        {
            return InviteErrors.Result(InviteError.UnknownInvite);
        }

        var result = invites.Update(id, request, await CallerAsync().ConfigureAwait(false));
        return result.Error is { } error ? InviteErrors.Result(error) : result.Value!;
    }

    /// <summary>Elimina un invito; 204.</summary>
    [HttpDelete("{inviteId}")]
    public async Task<ActionResult> Delete([FromRoute] string inviteId)
    {
        if (!Guid.TryParse(inviteId, out var id))
        {
            return InviteErrors.Result(InviteError.UnknownInvite);
        }

        return invites.Delete(id, await CallerAsync().ConfigureAwait(false)) is { } error
            ? InviteErrors.Result(error)
            : NoContent();
    }

    /// <summary>Aggiorna le impostazioni globali degli inviti; 200.</summary>
    [HttpPut("Settings")]
    public async Task<ActionResult<InviteSettingsDto>> UpdateSettings([FromBody] UpdateInviteSettingsRequest? request)
    {
        var result = invites.UpdateSettings(request, await CallerAsync().ConfigureAwait(false));
        return result.Error is { } error ? InviteErrors.Result(error) : result.Value!;
    }

    /// <summary>Imposta, estende o rimuove la scadenza di un utente; 204.</summary>
    [HttpPut("Users/{userId}/Expiry")]
    public async Task<ActionResult> SetUserExpiry(
        [FromRoute] string userId,
        [FromBody] SetUserExpiryRequest? request)
    {
        if (!Guid.TryParse(userId, out var id))
        {
            return InviteErrors.Result(InviteError.UnknownUser);
        }

        if (request is null)
        {
            return InviteErrors.Result(InviteError.InvalidSettings);
        }

        return await invites.SetUserExpiryAsync(
                id, request.ExpiresAt, request.ReEnable, await CallerAsync().ConfigureAwait(false))
            .ConfigureAwait(false) is { } error
            ? InviteErrors.Result(error)
            : NoContent();
    }

    /// <summary>Abilita o disattiva un utente; 204.</summary>
    [HttpPut("Users/{userId}/Enabled")]
    public async Task<ActionResult> SetUserEnabled(
        [FromRoute] string userId,
        [FromBody] SetUserEnabledRequest? request)
    {
        if (!Guid.TryParse(userId, out var id))
        {
            return InviteErrors.Result(InviteError.UnknownUser);
        }

        if (request is null)
        {
            return InviteErrors.Result(InviteError.InvalidSettings);
        }

        return await invites.SetUserEnabledAsync(
                id, request.Enabled, await CallerAsync().ConfigureAwait(false))
            .ConfigureAwait(false) is { } error
            ? InviteErrors.Result(error)
            : NoContent();
    }

    private async Task<Guid> CallerAsync() =>
        (await authorizationContext.GetAuthorizationInfo(HttpContext).ConfigureAwait(false)).UserId;
}
