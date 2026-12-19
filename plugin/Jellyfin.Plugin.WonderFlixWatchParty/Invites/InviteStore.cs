using System.Text.Json;
using Jellyfin.Plugin.WonderFlixWatchParty.Hub;
using MediaBrowser.Common.Configuration;
using Microsoft.Extensions.Logging;

namespace Jellyfin.Plugin.WonderFlixWatchParty.Invites;

/// <summary>
/// invites.json su disco, accanto a contacts.json e inbox.json nelle configurazioni dei plugin.
/// Non è sicuro tra thread: lo usa solo <see cref="InviteRegistry"/>, sotto lock.
/// </summary>
public sealed class InviteStore(string filePath, ILogger<InviteStore> logger)
{
    public const string FileName = "invites.json";

    private static readonly JsonSerializerOptions Options = new() { WriteIndented = true };

    public string FilePath { get; } = filePath;

    public static string DefaultPath(IApplicationPaths paths) =>
        Path.Combine(paths.PluginConfigurationsPath, FriendStore.FolderName, FileName);

    /// <summary>
    /// Legge il file; vuoto se non c'è. Un file illeggibile o invalido va in
    /// invites.json.bad e si riparte vuoti; se lo spostamento fallisce si riparte
    /// vuoti lo stesso (il prossimo salvataggio lo sovrascrive).
    /// </summary>
    public InviteFile Load()
    {
        if (!File.Exists(FilePath))
        {
            return new InviteFile();
        }

        try
        {
            var file = JsonSerializer.Deserialize<InviteFile>(File.ReadAllText(FilePath))
                ?? throw new FormatException("file vuoto");
            var (invites, users) = FromFile(file);
            return ToNormalizedFile(invites, users);
        }
        catch (Exception ex) when (ex is JsonException or FormatException)
        {
            var bad = FilePath + ".bad";
            try
            {
                File.Move(FilePath, bad, overwrite: true);
                logger.LogWarning(ex, "Inviti illeggibili: file spostato in {Path}, si riparte vuoti", bad);
            }
            catch (Exception moveError) when (moveError is IOException or UnauthorizedAccessException)
            {
                logger.LogWarning(moveError, "Inviti illeggibili e non spostabili in {Path}: si riparte vuoti, il prossimo salvataggio sovrascrive {File}", bad, FilePath);
            }

            return new InviteFile();
        }
    }

    /// <summary>
    /// Scrive il file in modo atomico: prima un file temporaneo nella stessa cartella
    /// con flush su disco, poi rinomina sopra quello vecchio.
    /// </summary>
    public void Save(InviteFile data)
    {
        var normalized = NormalizeForSave(data);
        Directory.CreateDirectory(Path.GetDirectoryName(FilePath)!);
        var temporary = FilePath + ".tmp";
        using (var stream = new FileStream(temporary, FileMode.Create, FileAccess.Write, FileShare.None))
        {
            JsonSerializer.Serialize(stream, normalized, Options);

            // Su disco prima della rinomina: evita file vuoti in caso di spegnimento improvviso.
            stream.Flush(flushToDisk: true);
        }

        File.Move(temporary, FilePath, overwrite: true);
    }

    /// <summary>Valida e converte il file deserializzato; lancia <see cref="FormatException"/> se incoerente.</summary>
    internal static (Dictionary<Guid, InviteRecord> Invites, Dictionary<Guid, UserExpiryRecord> Users) FromFile(InviteFile file)
    {
        var invites = new Dictionary<Guid, InviteRecord>();
        var codes = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
        foreach (var (key, value) in file.Invites ?? [])
        {
            if (!Guid.TryParse(key, out var id) || id == Guid.Empty || value is null)
            {
                throw new FormatException("invito non valido");
            }

            if (value.Id == Guid.Empty || value.Id != id)
            {
                throw new FormatException("id invito non valido");
            }

            if (InviteRules.CleanSlug(value.Code) is not { } cleanedCode)
            {
                throw new FormatException("slug invito non valido");
            }

            if (!codes.Add(cleanedCode))
            {
                throw new FormatException("slug invito duplicato");
            }

            if (value.Uses < 0)
            {
                throw new FormatException("conteggio usi negativo");
            }

            if (value.MaxUses is <= 0)
            {
                throw new FormatException("limite usi non valido");
            }

            if (value.UserDurationMinutes is <= 0)
            {
                throw new FormatException("durata utente non valida");
            }

            if (value.TemplateUserId == Guid.Empty)
            {
                throw new FormatException("utente modello non valido");
            }

            foreach (var redemption in value.RedeemedBy ?? [])
            {
                if (redemption is null || redemption.UserId == Guid.Empty)
                {
                    throw new FormatException("riscatto invito non valido");
                }
            }

            var copy = value.Copy();
            copy.Code = cleanedCode;
            invites[id] = copy;
        }

        var users = new Dictionary<Guid, UserExpiryRecord>();
        foreach (var (key, value) in file.Users ?? [])
        {
            if (!Guid.TryParse(key, out var userId) || userId == Guid.Empty || value is null)
            {
                throw new FormatException("scadenza utente non valida");
            }

            if (value.UserId == Guid.Empty || value.UserId != userId)
            {
                throw new FormatException("id utente scadenza non valido");
            }

            users[userId] = value.Copy();
        }

        return (invites, users);
    }

    private static InviteFile NormalizeForSave(InviteFile data)
    {
        var (invites, users) = FromFile(data);
        return ToNormalizedFile(invites, users);
    }

    private static InviteFile ToNormalizedFile(
        IReadOnlyDictionary<Guid, InviteRecord> invites,
        IReadOnlyDictionary<Guid, UserExpiryRecord> users) => new()
        {
            Version = InviteFile.CurrentVersion,
            Invites = invites.ToDictionary(pair => pair.Key.ToString("N"), pair => (InviteRecord?)pair.Value.Copy()),
            Users = users.ToDictionary(pair => pair.Key.ToString("N"), pair => (UserExpiryRecord?)pair.Value.Copy()),
        };
}
