using System.Reflection;
using Jellyfin.Database.Implementations.Entities;
using Jellyfin.Plugin.WonderFlixWatchParty.Api;
using Jellyfin.Plugin.WonderFlixWatchParty.Hub;
using MediaBrowser.Controller.Net;
using Microsoft.AspNetCore.Authorization;
using Microsoft.AspNetCore.Http;
using Microsoft.AspNetCore.Mvc;
using Microsoft.Extensions.Logging.Abstractions;
using Microsoft.Extensions.Time.Testing;
using Xunit;

namespace Jellyfin.Plugin.WonderFlixWatchParty.Tests;

public sealed class HistoryControllerTests : IDisposable
{
    private readonly TempFolder _folder = new();
    private readonly FakeServer _server = new();
    private readonly FakeTimeProvider _time = new(new DateTimeOffset(2026, 12, 19, 18, 0, 0, TimeSpan.Zero));
    private readonly User _mario = new("mario", "provider", "reset");
    private readonly User _luigi = new("luigi", "provider", "reset");
    private readonly TestLibrary _library = new();
    private readonly WatchHistoryService _service;

    public HistoryControllerTests()
    {
        _server.Users[_mario.Id] = new UserRef(_mario.Id, "Mario", true, false);
        _server.Users[_luigi.Id] = new UserRef(_luigi.Id, "Luigi", true, false);
        var store = new WatchHistoryStore(_folder.WatchHistoryFile, NullLogger<WatchHistoryStore>.Instance);
        _service = new WatchHistoryService(store, _library, _server, _server, _time, NullLogger<WatchHistoryService>.Instance);
    }

    public void Dispose() => _folder.Dispose();

    private HistoryController Controller(User user)
    {
        var auth = new AuthorizationInfo { DeviceId = "d", Client = "WonderFlix", User = user, IsAuthenticated = true };
        return new HistoryController(new FakeAuthorizationContext(auth), _service)
        {
            ControllerContext = new ControllerContext { HttpContext = new DefaultHttpContext() },
        };
    }

    [Fact]
    public void ControllerIsAvailableToAllAuthenticatedUsers()
    {
        var authorize = Assert.Single(typeof(HistoryController).GetCustomAttributes<AuthorizeAttribute>());
        Assert.Null(authorize.Policy);
    }

    [Fact]
    public async Task ScopesHistoryAndDeletesToAuthenticatedCaller()
    {
        var movie = Guid.NewGuid();
        _library.Visible[(_mario.Id, movie)] = new PlayedLibraryItem(movie, "Movie", "Dune", null, null, null, null, null, 2021, 1000, null, 0, null, null, null, null);
        _library.Visible[(_luigi.Id, movie)] = new PlayedLibraryItem(movie, "Movie", "Dune", null, null, null, null, null, 2021, 1000, null, 0, null, null, null, null);
        _service.Report(new WatchHistoryReport("s1", _mario.Id, movie, "Movie", null, 95, 100, false, _time.GetUtcNow()), stopped: true);
        _service.Report(new WatchHistoryReport("s2", _luigi.Id, movie, "Movie", null, 95, 100, false, _time.GetUtcNow()), stopped: true);

        var marioRes = (await Controller(_mario).GetHistory()).Value!;
        var marioEntryId = Assert.Single(marioRes.Entries).EntryId!;
        var luigiEntryId = Assert.Single((await Controller(_luigi).GetHistory()).Value!.Entries).EntryId!;

        // Luigi cannot delete Mario's entry, and endpoint still returns 204.
        Assert.IsType<NoContentResult>(await Controller(_luigi).RemoveEntry(marioEntryId));
        Assert.Single((await Controller(_mario).GetHistory()).Value!.Entries);

        // Removing existing and non-existing entry/item returns 204 idempotently.
        Assert.IsType<NoContentResult>(await Controller(_mario).RemoveEntry(marioEntryId));
        Assert.IsType<NoContentResult>(await Controller(_mario).RemoveEntry("missing"));
        Assert.IsType<NoContentResult>(await Controller(_mario).RemoveItem(movie.ToString("N")));
        Assert.IsType<NoContentResult>(await Controller(_luigi).RemoveItem(movie.ToString("N")));
        Assert.Empty((await Controller(_luigi).GetHistory()).Value!.Entries);
        Assert.NotNull(luigiEntryId);
    }

    [Theory]
    [InlineData("series")]
    [InlineData("season")]
    [InlineData(" ")]
    public async Task InvalidKindReturnsBadRequest(string kind)
    {
        var result = await Controller(_mario).GetHistory(kind: kind);
        Assert.IsType<BadRequestResult>(result.Result);
    }

    [Fact]
    public async Task InvalidItemIdReturnsBadRequest()
    {
        Assert.IsType<BadRequestResult>(await Controller(_mario).RemoveItem("not-a-guid"));
    }

    private sealed class TestLibrary : IWatchHistoryLibrary
    {
        public Dictionary<(Guid UserId, Guid ItemId), PlayedLibraryItem> Visible { get; } = [];
        public IReadOnlyList<PlayedLibraryItem> GetPlayedItems(Guid userId) => [];
        public IReadOnlyDictionary<Guid, PlayedLibraryItem> GetVisibleItems(Guid userId, IEnumerable<Guid> itemIds)
        {
            var result = new Dictionary<Guid, PlayedLibraryItem>();
            foreach (var id in itemIds)
            {
                if (Visible.TryGetValue((userId, id), out var item))
                {
                    result[id] = item;
                }
            }

            return result;
        }
    }
}
