namespace Jellyfin.Plugin.WonderFlixWatchParty.Invites;

/// <summary>Codici di errore delle operazioni sugli inviti e sulla scadenza utenti.</summary>
public enum InviteError
{
    InvalidInvite,
    InvalidCode,
    InvalidUsername,
    WeakPassword,
    InvalidEmail,
    InvalidDiscord,
    MemberNotFound,
    InvalidSettings,
    UnknownInvite,
    UnknownUser,
    NotAllowed,
    UsernameTaken,
    CodeTaken,
    TemplateMissing,
    InviteExpired,
    InviteExhausted,
    InviteRevoked,
    RateLimited,
    SendFailed,
    ChannelOff,
}

/// <summary>Esito di un'operazione sugli inviti: un valore oppure un errore tipizzato.</summary>
public sealed record InviteResult<T>(T? Value, InviteError? Error)
{
    public static InviteResult<T> Ok(T value) => new(value, null);

    public static InviteResult<T> Fail(InviteError error) => new(default, error);
}
