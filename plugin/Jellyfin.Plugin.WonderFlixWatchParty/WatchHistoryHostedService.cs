using Jellyfin.Plugin.WonderFlixWatchParty.Hub;
using Jellyfin.Plugin.WonderFlixWatchParty.Server;
using MediaBrowser.Controller.Library;
using MediaBrowser.Controller.Session;
using Microsoft.Extensions.Hosting;
using Microsoft.Extensions.Logging;

namespace Jellyfin.Plugin.WonderFlixWatchParty;

/// <summary>
/// Cronologia personale di visione in background: carica watch_history.json
/// all'avvio, ascolta progresso e stop di tutti i client Jellyfin e ripulisce
/// sessioni chiuse e utenti eliminati ogni <see cref="CleanupInterval"/>.
/// </summary>
public sealed class WatchHistoryHostedService(
    ISessionManager sessionManager,
    WatchHistoryService history,
    TimeProvider time,
    ILogger<WatchHistoryHostedService> logger) : IHostedService, IDisposable
{
    public static readonly TimeSpan CleanupInterval = TimeSpan.FromHours(6);

    private ITimer? _timer;

    public Task StartAsync(CancellationToken cancellationToken)
    {
        try
        {
            history.Load();
        }
        catch (Exception ex)
        {
            logger.LogWarning(ex, "Cronologia visioni non caricata all'avvio");
        }

        sessionManager.PlaybackProgress += OnPlaybackProgress;
        sessionManager.PlaybackStopped += OnPlaybackStopped;
        _timer = time.CreateTimer(_ => Cleanup(), null, CleanupInterval, CleanupInterval);
        return Task.CompletedTask;
    }

    public Task StopAsync(CancellationToken cancellationToken)
    {
        sessionManager.PlaybackProgress -= OnPlaybackProgress;
        sessionManager.PlaybackStopped -= OnPlaybackStopped;
        _timer?.Dispose();
        _timer = null;
        return Task.CompletedTask;
    }

    public void Dispose() => _timer?.Dispose();

    // Arriva dentro la richiesta del client senza try/catch di Jellyfin:
    // un errore qui farebbe fallire il resoconto di riproduzione.
    private void OnPlaybackProgress(object? sender, PlaybackProgressEventArgs e) =>
        Handle(e, stopped: false);

    private void OnPlaybackStopped(object? sender, PlaybackStopEventArgs e) =>
        Handle(e, stopped: true);

    private void Handle(PlaybackProgressEventArgs e, bool stopped)
    {
        try
        {
            if (WatchHistoryPlayback.Report(e) is { } report)
            {
                history.Report(report, stopped);
            }
        }
        catch (Exception ex)
        {
            logger.LogWarning(ex, "Resoconto di riproduzione per cronologia non gestito");
        }
    }

    private void Cleanup()
    {
        try
        {
            var removed = history.Cleanup();
            if (removed > 0)
            {
                logger.LogDebug("Tolte {Count} voci dalla cronologia visioni", removed);
            }
        }
        catch (Exception ex)
        {
            logger.LogWarning(ex, "Pulizia della cronologia visioni non riuscita");
        }
    }
}
