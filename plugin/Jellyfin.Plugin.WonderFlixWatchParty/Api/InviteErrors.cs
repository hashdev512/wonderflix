using Jellyfin.Plugin.WonderFlixWatchParty.Invites;
using Jellyfin.Plugin.WonderFlixWatchParty.Protocol;
using Microsoft.AspNetCore.Http;
using Microsoft.AspNetCore.Mvc;

namespace Jellyfin.Plugin.WonderFlixWatchParty.Api;

/// <summary>
/// Da errore degli inviti a stato HTTP e {Code}. Mai 404: per l'app un 404
/// vuol dire plugin senza la funzione.
/// </summary>
internal static class InviteErrors
{
    public static ObjectResult Result(InviteError error)
    {
        var status = error switch
        {
            InviteError.InvalidInvite
                or InviteError.InvalidCode
                or InviteError.InvalidUsername
                or InviteError.WeakPassword
                or InviteError.InvalidEmail
                or InviteError.InvalidDiscord
                or InviteError.MemberNotFound
                or InviteError.InvalidSettings
                or InviteError.UnknownInvite
                or InviteError.UnknownUser => StatusCodes.Status400BadRequest,
            InviteError.NotAllowed => StatusCodes.Status403Forbidden,
            InviteError.UsernameTaken
                or InviteError.CodeTaken
                or InviteError.TemplateMissing => StatusCodes.Status409Conflict,
            InviteError.InviteExpired
                or InviteError.InviteExhausted
                or InviteError.InviteRevoked => StatusCodes.Status410Gone,
            InviteError.RateLimited => StatusCodes.Status429TooManyRequests,
            InviteError.SendFailed => StatusCodes.Status502BadGateway,
            InviteError.ChannelOff => StatusCodes.Status503ServiceUnavailable,
            _ => StatusCodes.Status400BadRequest,
        };
        return new ObjectResult(new InviteErrorDto(error.ToString())) { StatusCode = status };
    }
}
