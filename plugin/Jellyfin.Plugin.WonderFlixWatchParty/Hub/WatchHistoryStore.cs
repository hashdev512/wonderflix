using System.Text.Json;
using MediaBrowser.Common.Configuration;
using Microsoft.Extensions.Logging;

namespace Jellyfin.Plugin.WonderFlixWatchParty.Hub;

/// <summary>
/// watch_history.json su disco, accanto a inbox.json e activity.json nelle
/// configurazioni dei plugin. Non è sicuro tra thread: lo usa solo
/// WatchHistoryService, sotto lock.
/// </summary>
public sealed class WatchHistoryStore(string filePath, ILogger<WatchHistoryStore> logger)
{
    public const string FileName = "watch_history.json";

    private static readonly JsonSerializerOptions Options = new() { WriteIndented = true };

    public string FilePath { get; } = filePath;

    public static string DefaultPath(IApplicationPaths paths) =>
        Path.Combine(paths.PluginConfigurationsPath, FriendStore.FolderName, FileName);

    /// <summary>
    /// Legge il file; vuoto se non c'è. Un file illeggibile va in
    /// watch_history.json.bad e si riparte vuoti; se non si riesce a spostarlo
    /// si riparte vuoti lo stesso (il prossimo salvataggio lo sovrascrive).
    /// </summary>
    public WatchHistoryBook Load()
    {
        if (!File.Exists(FilePath))
        {
            return new WatchHistoryBook();
        }

        try
        {
            var file = JsonSerializer.Deserialize<WatchHistoryFile>(File.ReadAllText(FilePath))
                ?? throw new FormatException("file vuoto");
            return WatchHistoryBook.FromFile(file);
        }
        catch (Exception ex) when (ex is JsonException or FormatException)
        {
            var bad = FilePath + ".bad";
            try
            {
                File.Move(FilePath, bad, overwrite: true);
                logger.LogWarning(ex, "Cronologia visioni illeggibile: file spostato in {Path}, si riparte vuoti", bad);
            }
            catch (Exception moveError) when (moveError is IOException or UnauthorizedAccessException)
            {
                logger.LogWarning(moveError, "Cronologia visioni illeggibile e non spostabile in {Path}: si riparte vuoti, il prossimo salvataggio sovrascrive {File}", bad, FilePath);
            }

            return new WatchHistoryBook();
        }
    }

    /// <summary>
    /// Scrive il file in modo atomico: prima un file temporaneo nella stessa
    /// cartella, poi lo rinomina sopra quello vecchio.
    /// </summary>
    public void Save(WatchHistoryBook book)
    {
        Directory.CreateDirectory(Path.GetDirectoryName(FilePath)!);
        var temporary = FilePath + ".tmp";
        using (var stream = new FileStream(temporary, FileMode.Create, FileAccess.Write, FileShare.None))
        {
            JsonSerializer.Serialize(stream, book.ToFile(), Options);

            // Su disco prima della rinomina: senza, una caduta di corrente lascia il file vuoto.
            stream.Flush(flushToDisk: true);
        }

        File.Move(temporary, FilePath, overwrite: true);
    }
}
