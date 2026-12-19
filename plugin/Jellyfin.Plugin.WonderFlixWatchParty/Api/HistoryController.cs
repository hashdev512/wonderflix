using System.Net.Mime;
using Jellyfin.Plugin.WonderFlixWatchParty.Hub;
using Jellyfin.Plugin.WonderFlixWatchParty.Protocol;
using MediaBrowser.Controller.Net;
using Microsoft.AspNetCore.Authorization;
using Microsoft.AspNetCore.Mvc;

namespace Jellyfin.Plugin.WonderFlixWatchParty.Api;

/// <summary>
/// Cronologia personale di visione: disponibile per tutti gli utenti
/// autenticati (senza SyncPlayHasAccess, come <see cref="InboxController"/>).
/// Mai 404: gli id di rotta sono stringhe per rispondere 400 su valori non validi.
/// </summary>
[ApiController]
[Route("WonderFlixWatchParty")]
[Authorize]
[Produces(MediaTypeNames.Application.Json)]
public class HistoryController(
    IAuthorizationContext authorizationContext,
    WatchHistoryService history) : ControllerBase
{
    /// <summary>Le voci della cronologia personale di chi chiama.</summary>
    [HttpGet("History")]
    public async Task<ActionResult<WatchHistoryResponse>> GetHistory(
        [FromQuery] int startIndex = 0,
        [FromQuery] int limit = WatchHistoryService.DefaultLimit,
        [FromQuery] string? kind = null)
    {
        if (!IsValidKind(kind))
        {
            return BadRequest();
        }

        return history.GetHistory(await CallerAsync().ConfigureAwait(false), kind, startIndex, limit);
    }

    /// <summary>Toglie una singola voce del registro di chi chiama; 204 anche se non c'è.</summary>
    [HttpDelete("History/Entries/{entryId}")]
    public async Task<ActionResult> RemoveEntry([FromRoute] string entryId)
    {
        history.RemoveEntry(await CallerAsync().ConfigureAwait(false), entryId);
        return NoContent();
    }

    /// <summary>Toglie tutte le voci del registro di chi chiama per quell'elemento; 400 su id non valido.</summary>
    [HttpDelete("History/Items/{itemId}")]
    public async Task<ActionResult> RemoveItem([FromRoute] string itemId)
    {
        if (!Guid.TryParse(itemId, out var id))
        {
            return BadRequest();
        }

        history.RemoveItem(await CallerAsync().ConfigureAwait(false), id);
        return NoContent();
    }

    private static bool IsValidKind(string? kind) =>
        string.IsNullOrEmpty(kind)
        || string.Equals(kind, "all", StringComparison.OrdinalIgnoreCase)
        || string.Equals(kind, "movie", StringComparison.OrdinalIgnoreCase)
        || string.Equals(kind, "episode", StringComparison.OrdinalIgnoreCase);

    private async Task<Guid> CallerAsync() =>
        (await authorizationContext.GetAuthorizationInfo(HttpContext).ConfigureAwait(false)).UserId;
}
