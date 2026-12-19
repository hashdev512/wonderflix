using Jellyfin.Plugin.WonderFlixWatchParty.Configuration;
using Jellyfin.Plugin.WonderFlixWatchParty.Invites;

namespace Jellyfin.Plugin.WonderFlixWatchParty.Server;

/// <summary>Adattatore delle impostazioni degli inviti sulla configurazione del plugin.</summary>
public sealed class PluginInviteSettings : IInviteSettings
{
    // Senza plugin (nei test) valgono i predefiniti.
    private static readonly PluginConfiguration Defaults = new();

    // Un salvataggio alla volta: due admin che salvano insieme non si mescolano.
    private readonly Lock _saveLock = new();

    // Si legge ogni volta: salvando dalla Dashboard Jellyfin sostituisce l'oggetto.
    private static PluginConfiguration Config => Plugin.Instance?.Configuration ?? Defaults;

    public string PublicUrl =>
        InviteRules.CleanPublicUrl(Config.InvitePublicUrl, out var cleaned) ? cleaned : string.Empty;

    public Guid? DefaultTemplateUserId =>
        InviteRules.ParseTemplateUserId(Config.InviteDefaultTemplateUserId, out var userId) ? userId : null;

    public bool HasInvalidDefaultTemplate =>
        !InviteRules.ParseTemplateUserId(Config.InviteDefaultTemplateUserId, out _);

    public int ExpiryWarningHours => InviteRules.ClampWarningHours(Config.InviteExpiryWarningHours);

    public void Update(string publicUrl, Guid? defaultTemplateUserId, int expiryWarningHours)
    {
        if (!InviteRules.CleanPublicUrl(publicUrl, out var cleanedUrl))
        {
            throw new ArgumentException("Indirizzo pubblico non valido.", nameof(publicUrl));
        }

        if (defaultTemplateUserId == Guid.Empty)
        {
            throw new ArgumentException("Utente modello non valido.", nameof(defaultTemplateUserId));
        }

        lock (_saveLock)
        {
            var plugin = Plugin.Instance;
            if (plugin is null)
            {
                return;
            }

            var config = plugin.Configuration;
            config.InvitePublicUrl = cleanedUrl;
            config.InviteDefaultTemplateUserId = defaultTemplateUserId?.ToString("N") ?? string.Empty;
            config.InviteExpiryWarningHours = InviteRules.ClampWarningHours(expiryWarningHours);
            plugin.SaveConfiguration();
        }
    }
}
