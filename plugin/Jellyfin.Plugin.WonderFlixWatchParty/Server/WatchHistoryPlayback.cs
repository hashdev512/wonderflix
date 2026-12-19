using Jellyfin.Plugin.WonderFlixWatchParty.Hub;
using MediaBrowser.Controller.Entities.Movies;
using MediaBrowser.Controller.Entities.TV;
using MediaBrowser.Controller.Library;

namespace Jellyfin.Plugin.WonderFlixWatchParty.Server;

/// <summary>Eventi di riproduzione di Jellyfin come li vede la cronologia personale.</summary>
public static class WatchHistoryPlayback
{
    /// <summary>
    /// Il resoconto di un evento di riproduzione da qualsiasi client Jellyfin
    /// per film ed episodi reali, esclusi gli avanzamenti automatici del server.
    /// </summary>
    public static WatchHistoryReport? Report(PlaybackProgressEventArgs e)
    {
        if (e.IsAutomated
            || e.Session is not { } session
            || string.IsNullOrEmpty(session.Id)
            || session.UserId.Equals(Guid.Empty))
        {
            return null;
        }

        string kind;
        Guid? seriesId;
        switch (e.Item)
        {
            case Movie { IsVirtualItem: false }:
                kind = "Movie";
                seriesId = null;
                break;
            case Episode { IsVirtualItem: false } episode:
                kind = "Episode";
                seriesId = episode.SeriesId == Guid.Empty ? null : episode.SeriesId;
                break;
            default:
                return null;
        }

        long? runtimeTicks = e.Item.RunTimeTicks is > 0 ? e.Item.RunTimeTicks : null;
        // LastPlaybackCheckIn è in UTC, a volte senza dirlo.
        var lastCheckIn = new DateTimeOffset(DateTime.SpecifyKind(session.LastPlaybackCheckIn, DateTimeKind.Utc));
        return new WatchHistoryReport(
            session.Id,
            session.UserId,
            e.Item.Id,
            kind,
            seriesId,
            e.PlaybackPositionTicks ?? 0,
            runtimeTicks,
            e is PlaybackStopEventArgs { PlayedToCompletion: true },
            lastCheckIn);
    }
}
