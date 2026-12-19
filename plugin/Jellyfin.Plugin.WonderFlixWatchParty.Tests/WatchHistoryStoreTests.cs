using Jellyfin.Plugin.WonderFlixWatchParty.Hub;
using MediaBrowser.Common.Configuration;
using Microsoft.Extensions.Logging.Abstractions;
using Xunit;

namespace Jellyfin.Plugin.WonderFlixWatchParty.Tests;

public sealed class WatchHistoryStoreTests : IDisposable
{
    private readonly TempFolder _folder = new();

    public void Dispose() => _folder.Dispose();

    private WatchHistoryStore Store() => new(_folder.WatchHistoryFile, NullLogger<WatchHistoryStore>.Instance);

    [Fact]
    public void AMissingFileReturnsAnEmptyBook()
    {
        var book = Store().Load();

        Assert.Empty(book.Entries(Guid.NewGuid()));
        Assert.False(File.Exists(_folder.WatchHistoryFile));
    }

    [Fact]
    public void SavedEntriesRoundTripAtomically()
    {
        var user = Guid.NewGuid();
        var item = Guid.NewGuid();
        var series = Guid.NewGuid();
        var at = new DateTimeOffset(2026, 12, 19, 18, 0, 0, TimeSpan.Zero);
        var book = new WatchHistoryBook();
        book.Record(user, item, "Episode", series, at, 30_000_000_000, TimeSpan.FromMinutes(15));

        Store().Save(book);
        var loaded = Store().Load();

        var entry = Assert.Single(loaded.Entries(user));
        Assert.Equal(item, entry.ItemId);
        Assert.Equal("Episode", entry.Kind);
        Assert.Equal(series, entry.SeriesId);
        Assert.Equal(at, entry.WatchedAt);
        Assert.Equal(30_000_000_000, entry.DurationTicks);
        Assert.False(File.Exists(_folder.WatchHistoryFile + ".tmp"));
    }

    [Fact]
    public void CorruptFileMovesToBadAndStartsEmpty()
    {
        Directory.CreateDirectory(Path.GetDirectoryName(_folder.WatchHistoryFile)!);
        File.WriteAllText(_folder.WatchHistoryFile, "{ corrupt");

        var book = Store().Load();

        Assert.Empty(book.Entries(Guid.NewGuid()));
        Assert.True(File.Exists(_folder.WatchHistoryFile + ".bad"));
        Assert.False(File.Exists(_folder.WatchHistoryFile));
    }

    [Fact]
    public void CorruptFileThatCannotMoveStillStartsEmpty()
    {
        Directory.CreateDirectory(Path.GetDirectoryName(_folder.WatchHistoryFile)!);
        File.WriteAllText(_folder.WatchHistoryFile, "{\"Users\":{\"invalid\":[]}}");
        Directory.CreateDirectory(_folder.WatchHistoryFile + ".bad");

        var book = Store().Load();

        Assert.Empty(book.Entries(Guid.NewGuid()));
    }

    [Fact]
    public void DefaultPathIsNextToActivity()
    {
        var (paths, stub) = InterfaceStub<IApplicationPaths>.Create();
        stub.Handlers["get_PluginConfigurationsPath"] = _ => Path.Combine("data", "plugins", "configurations");

        Assert.Equal(
            Path.Combine("data", "plugins", "configurations", "WonderFlixWatchParty", "watch_history.json"),
            WatchHistoryStore.DefaultPath(paths));
    }
}
