using Jellyfin.Plugin.WonderFlixWatchParty.Invites;
using Microsoft.Extensions.Hosting;
using Microsoft.Extensions.Logging;

namespace Jellyfin.Plugin.WonderFlixWatchParty;

/// <summary>
/// Legge gli inviti all'avvio e controlla le scadenze degli account temporanei:
/// la prima volta dopo <see cref="FirstRun"/>, poi ogni <see cref="Interval"/>.
/// Un giro alla volta: un tick che ne trova uno in corso salta.
/// </summary>
public sealed class InvitesHostedService(
    InviteRegistry registry,
    UserExpiryEnforcer enforcer,
    TimeProvider time,
    ILogger<InvitesHostedService> logger) : IHostedService, IDisposable
{
    /// <summary>Prima verifica dopo l'avvio.</summary>
    public static readonly TimeSpan FirstRun = TimeSpan.FromMinutes(1);

    /// <summary>Frequenza della verifica delle scadenze.</summary>
    public static readonly TimeSpan Interval = TimeSpan.FromMinutes(1);

    private CancellationTokenSource? _stop;
    private ITimer? _timer;
    private int _running;

    public Task StartAsync(CancellationToken cancellationToken)
    {
        try
        {
            registry.Load();
        }
        catch (Exception ex)
        {
            logger.LogWarning(ex, "Inviti non caricati all'avvio");
        }

        _stop = new CancellationTokenSource();
        _timer = time.CreateTimer(_ => _ = RunSafelyAsync(), null, FirstRun, Interval);
        return Task.CompletedTask;
    }

    public async Task StopAsync(CancellationToken cancellationToken)
    {
        _timer?.Dispose();
        _timer = null;

        if (_stop is { } stop)
        {
            try
            {
                await stop.CancelAsync().ConfigureAwait(false);
            }
            catch (OperationCanceledException)
            {
            }
            catch (ObjectDisposedException)
            {
            }
        }
    }

    public void Dispose()
    {
        _timer?.Dispose();
        _timer = null;

        if (_stop is { } stop)
        {
            _stop = null;
            stop.Cancel();
            stop.Dispose();
        }
    }

    private async Task RunSafelyAsync()
    {
        if (Interlocked.CompareExchange(ref _running, 1, 0) != 0)
        {
            return;
        }

        var stop = _stop;
        try
        {
            if (stop is null || stop.IsCancellationRequested)
            {
                return;
            }

            await enforcer.RunAsync(stop.Token).ConfigureAwait(false);
        }
        catch (OperationCanceledException) when (stop is null || IsCanceledSafely(stop))
        {
        }
        catch (ObjectDisposedException)
        {
        }
        catch (Exception ex)
        {
            logger.LogWarning(ex, "Verifica scadenze inviti non riuscita");
        }
        finally
        {
            Volatile.Write(ref _running, 0);
        }
    }

    private static bool IsCanceledSafely(CancellationTokenSource stop)
    {
        try
        {
            return stop.IsCancellationRequested;
        }
        catch (ObjectDisposedException)
        {
            return true;
        }
    }
}
