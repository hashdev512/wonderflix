using System.Net.Mime;
using Jellyfin.Plugin.WonderFlixWatchParty.Invites;
using Jellyfin.Plugin.WonderFlixWatchParty.Protocol;
using Microsoft.AspNetCore.Authorization;
using Microsoft.AspNetCore.Http;
using Microsoft.AspNetCore.Mvc;

namespace Jellyfin.Plugin.WonderFlixWatchParty.Api;

/// <summary>
/// Endpoint pubblici degli inviti: senza accesso Jellyfin, su un controller
/// separato perché un [Authorize] sulla classe non si allarga con [AllowAnonymous].
/// </summary>
[ApiController]
[Route("WonderFlixWatchParty/Invites/Public")]
[AllowAnonymous]
[Produces(MediaTypeNames.Application.Json)]
public class InvitesPublicController(InviteService invites) : ControllerBase
{
    /// <summary>Dettagli pubblici di un link d'invito attivo.</summary>
    [HttpGet("{code}")]
    public ActionResult<PublicInviteDto> Get([FromRoute] string code)
    {
        var result = invites.GetPublic(code, RemoteIp());
        return result.Error is { } error ? InviteErrors.Result(error) : result.Value!;
    }

    /// <summary>Riscatta un invito creando un nuovo utente Jellyfin; 201.</summary>
    [HttpPost("{code}/Redeem")]
    [RequestSizeLimit(8192)]
    public async Task<ActionResult<RedeemInviteResponse>> Redeem(
        [FromRoute] string code,
        [FromBody] RedeemInviteRequest? request)
    {
        var result = await invites.RedeemAsync(code, request, RemoteIp(), HttpContext.RequestAborted)
            .ConfigureAwait(false);
        return result.Error is { } error
            ? InviteErrors.Result(error)
            : StatusCode(StatusCodes.Status201Created, result.Value!);
    }

    // Usa solo l'indirizzo del socket: X-Forwarded-For è falsificabile dal client.
    private string RemoteIp() => HttpContext?.Connection.RemoteIpAddress?.ToString() ?? "unknown";
}
