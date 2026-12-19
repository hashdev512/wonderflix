using Jellyfin.Plugin.WonderFlixWatchParty.Hub;
using MediaBrowser.Controller.Entities.Movies;
using MediaBrowser.Controller.Library;
using MediaBrowser.Controller.Session;
using Microsoft.Extensions.Logging;
using Microsoft.Extensions.Logging.Abstractions;
using Microsoft.Extensions.Time.Testing;
using Xunit;

namespace Jellyfin.Plugin.WonderFlixWatchParty.Tests;

public sealed class WatchHistoryHostedServiceTests : IDisposable
{
    private readonly TempFolder _folder = new();
    private readonly FakeServer _server = new();
    private readonly FakeTimeProvider _time = new(new DateTimeOffset(2026, 12, 19, 18, 0, 0, TimeSpan.Zero));
    private readonly ISessionManager _manager;
    private readonly InterfaceStub<ISessionManager> _stub;
    private EventHandler<PlaybackProgressEventArgs>? _progress;
    private EventHandler<PlaybackStopEventArgs>? _stopped;

    public WatchHistoryHostedServiceTests()
    {
        (_manager, _stub) = InterfaceStub<ISessionManager>.Create();
        _stub.Handlers["add_PlaybackProgress"] = args => { _progress = (EventHandler<PlaybackProgressEventArgs>?)args[0]; return null; };
        _stub.Handlers["add_PlaybackStopped"] = args => { _stopped = (EventHandler<PlaybackStopEventArgs>?)args[0]; return null; };
    }

    public void Dispose() => _folder.Dispose();

    private T Args<T>(UserRef user, Guid movieId, long position, long runtime, string client = "Jellyfin Web")
        where T : PlaybackProgressEventArgs, new() => new()
    {
        Session = new SessionInfo(_manager, NullLogger.Instance)
        {
            Id = "s-" + user.Name,
            Client = client,
            UserId = user.Id,
            LastPlaybackCheckIn = _time.GetUtcNow().UtcDateTime,
        },
        Item = new Movie { Id = movieId, RunTimeTicks = runtime },
        PlaybackPositionTicks = position,
    };

    [Fact]
    public async Task CapturesNonWonderFlixClientsAndRunsCleanupEverySixHours()
    {
        var mario = _server.AddUser("Mario");
        var store = new WatchHistoryStore(_folder.WatchHistoryFile, NullLogger<WatchHistoryStore>.Instance);
        var service = new WatchHistoryService(
            store, new EmptyLibrary(), _server, _server, _time, NullLogger<WatchHistoryService>.Instance);
        using var hosted = new WatchHistoryHostedService(_manager, service, _time, NullLogger<WatchHistoryHostedService>.Instance);
        await hosted.StartAsync(CancellationToken.None);

        Assert.NotNull(_progress);
        Assert.NotNull(_stopped);

        var movieId = Guid.NewGuid();
        _progress(_manager, Args<PlaybackProgressEventArgs>(mario, movieId, 90, 100, client: "Jellyfin Web"));
        Assert.Equal(movieId, Assert.Single(store.Load().Entries(mario.Id)).ItemId);

        _server.Users.Remove(mario.Id);
        _time.Advance(WatchHistoryHostedService.CleanupInterval);
        Assert.Empty(store.Load().Entries(mario.Id));

        await hosted.StopAsync(CancellationToken.None);
        Assert.Contains(_stub.Calls, c => c.Name == "remove_PlaybackProgress");
        Assert.Contains(_stub.Calls, c => c.Name == "remove_PlaybackStopped");
    }

    [Fact]
    public async Task FailingHandlerNeverThrowsToJellyfin()
    {
        var mario = _server.AddUser("Mario");
        var store = new WatchHistoryStore(Path.Combine(_folder.Path, "bad\0", "watch_history.json"), NullLogger<WatchHistoryStore>.Instance);
        var service = new WatchHistoryService(
            store, new EmptyLibrary(), _server, _server, _time, NullLogger<WatchHistoryService>.Instance);
        var logger = new RecordingLogger<WatchHistoryHostedService>();
        using var hosted = new WatchHistoryHostedService(_manager, service, _time, logger);
        await hosted.StartAsync(CancellationToken.None);

        var error = Record.Exception(() => _progress!(_manager, Args<PlaybackProgressEventArgs>(mario, Guid.NewGuid(), 95, 100)));

        Assert.Null(error);
        Assert.Contains(logger.Entries, e => e.Level == LogLevel.Warning);
        await hosted.StopAsync(CancellationToken.None);
    }

    private sealed class EmptyLibrary : IWatchHistoryLibrary
    {
        public IReadOnlyList<PlayedLibraryItem> GetPlayedItems(Guid userId) => [];
        public IReadOnlyDictionary<Guid, PlayedLibraryItem> GetVisibleItems(Guid userId, IEnumerable<Guid> itemIds) =>
            new Dictionary<Guid, PlayedLibraryItem>();
    }
}
