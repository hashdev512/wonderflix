using Jellyfin.Plugin.WonderFlixWatchParty.Server;
using MediaBrowser.Controller.Entities.Audio;
using MediaBrowser.Controller.Entities.Movies;
using MediaBrowser.Controller.Entities.TV;
using MediaBrowser.Controller.Library;
using MediaBrowser.Controller.Session;
using Microsoft.Extensions.Logging.Abstractions;
using Xunit;

namespace Jellyfin.Plugin.WonderFlixWatchParty.Tests;

public sealed class WatchHistoryPlaybackTests
{
    private readonly ISessionManager _manager;

    public WatchHistoryPlaybackTests()
    {
        (_manager, _) = InterfaceStub<ISessionManager>.Create();
    }

    private SessionInfo Session(Guid userId, string client = "Jellyfin Web", DateTime? checkIn = null) =>
        new(_manager, NullLogger.Instance)
        {
            Id = "sess-1",
            Client = client,
            UserId = userId,
            LastPlaybackCheckIn = checkIn ?? new DateTime(2026, 12, 19, 18, 0, 0, DateTimeKind.Unspecified),
        };

    [Fact]
    public void CapturesAllClientsAndNormalizesUtc()
    {
        var userId = Guid.NewGuid();
        var movieId = Guid.NewGuid();
        var seriesId = Guid.NewGuid();
        var episodeId = Guid.NewGuid();
        var checkIn = new DateTime(2026, 12, 19, 18, 30, 0, DateTimeKind.Unspecified);

        var movieReport = WatchHistoryPlayback.Report(new PlaybackProgressEventArgs
        {
            Session = Session(userId, "Infuse", checkIn),
            Item = new Movie { Id = movieId, RunTimeTicks = 1000 },
            PlaybackPositionTicks = 850,
        });

        Assert.NotNull(movieReport);
        Assert.Equal("Movie", movieReport.Kind);
        Assert.Equal(movieId, movieReport.ItemId);
        Assert.Null(movieReport.SeriesId);
        Assert.Equal(1000, movieReport.RuntimeTicks);
        Assert.Equal(850, movieReport.PositionTicks);
        Assert.False(movieReport.Completed);
        Assert.Equal(TimeSpan.Zero, movieReport.LastCheckIn.Offset);
        Assert.Equal(new DateTimeOffset(2026, 12, 19, 18, 30, 0, TimeSpan.Zero), movieReport.LastCheckIn);

        var epReport = WatchHistoryPlayback.Report(new PlaybackStopEventArgs
        {
            Session = Session(userId, "WonderFlix", checkIn),
            Item = new Episode { Id = episodeId, SeriesId = seriesId, RunTimeTicks = 2000 },
            PlaybackPositionTicks = 1900,
            PlayedToCompletion = true,
        });

        Assert.NotNull(epReport);
        Assert.Equal("Episode", epReport.Kind);
        Assert.Equal(seriesId, epReport.SeriesId);
        Assert.True(epReport.Completed);
    }

    [Fact]
    public void IgnoresAutomatedMissingUserVirtualAndUnsupportedItems()
    {
        var userId = Guid.NewGuid();

        Assert.Null(WatchHistoryPlayback.Report(new PlaybackProgressEventArgs
        {
            IsAutomated = true,
            Session = Session(userId),
            Item = new Movie { Id = Guid.NewGuid() },
        }));

        Assert.Null(WatchHistoryPlayback.Report(new PlaybackProgressEventArgs
        {
            Session = null,
            Item = new Movie { Id = Guid.NewGuid() },
        }));

        Assert.Null(WatchHistoryPlayback.Report(new PlaybackProgressEventArgs
        {
            Session = Session(Guid.Empty),
            Item = new Movie { Id = Guid.NewGuid() },
        }));

        Assert.Null(WatchHistoryPlayback.Report(new PlaybackProgressEventArgs
        {
            Session = Session(userId),
            Item = new Movie { Id = Guid.NewGuid(), IsVirtualItem = true },
        }));

        Assert.Null(WatchHistoryPlayback.Report(new PlaybackProgressEventArgs
        {
            Session = Session(userId),
            Item = new Episode { Id = Guid.NewGuid(), IsVirtualItem = true },
        }));

        Assert.Null(WatchHistoryPlayback.Report(new PlaybackProgressEventArgs
        {
            Session = Session(userId),
            Item = new Audio { Id = Guid.NewGuid() },
        }));
    }
}
