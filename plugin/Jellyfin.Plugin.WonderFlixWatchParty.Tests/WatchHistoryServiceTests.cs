using System.Text.Json;
using Jellyfin.Plugin.WonderFlixWatchParty.Hub;
using Microsoft.Extensions.Logging.Abstractions;
using Microsoft.Extensions.Time.Testing;
using Xunit;

namespace Jellyfin.Plugin.WonderFlixWatchParty.Tests;

public sealed class WatchHistoryServiceTests : IDisposable
{
    private readonly TempFolder _folder = new();
    private readonly FakeServer _server = new();
    private readonly FakeTimeProvider _time = new(new DateTimeOffset(2026, 12, 19, 18, 0, 0, TimeSpan.Zero));
    private readonly FakeWatchHistoryLibrary _library = new();
    private readonly WatchHistoryStore _store;
    private readonly WatchHistoryService _service;

    public WatchHistoryServiceTests()
    {
        _store = new WatchHistoryStore(_folder.WatchHistoryFile, NullLogger<WatchHistoryStore>.Instance);
        _service = new WatchHistoryService(
            _store, _library, _server, _server, _time, NullLogger<WatchHistoryService>.Instance);
    }

    public void Dispose() => _folder.Dispose();

    private PlayedLibraryItem Movie(Guid id, string title, DateTimeOffset? lastPlayed = null, int playCount = 0, int? year = 2024, long? runtime = 6_000_000_0000) =>
        new(id, "Movie", title, null, null, null, null, null, year, runtime, lastPlayed, playCount, "p-" + title, null, id, "b-" + title);

    private PlayedLibraryItem Episode(Guid id, string title, Guid seriesId, string seriesName, int season, int ep, DateTimeOffset? lastPlayed = null, int playCount = 0, long? runtime = 3_000_000_0000) =>
        new(id, "Episode", title, seriesId, seriesName, Guid.NewGuid(), season, ep, 2025, runtime, lastPlayed, playCount, "p-" + title, "sp-" + seriesName, seriesId, "sb-" + seriesName);

    private WatchHistoryReport Progress(string sessionId, Guid userId, Guid itemId, long position, long? runtime, DateTimeOffset? checkIn = null, string kind = "Movie", Guid? seriesId = null, bool completed = false) =>
        new(sessionId, userId, itemId, kind, seriesId, position, runtime, completed, checkIn ?? _time.GetUtcNow());

    [Fact]
    public void RecordsOnThresholdsCompletedAndFallbackAndIgnoresStaleReports()
    {
        var mario = _server.AddUser("Mario");
        var m1 = Guid.NewGuid();
        var m2 = Guid.NewGuid();
        var m3 = Guid.NewGuid();
        var m4 = Guid.NewGuid();
        var m5 = Guid.NewGuid();
        var m6 = Guid.NewGuid();
        foreach (var (id, name) in new[] { (m1, "M1"), (m2, "M2"), (m3, "M3"), (m4, "M4"), (m5, "M5"), (m6, "M6") })
        {
            _library.Visible[(mario.Id, id)] = Movie(id, name);
        }

        // Progress below 85%: ignored.
        _service.Report(Progress("s1", mario.Id, m1, 84, 100), stopped: false);
        Assert.Empty(_service.GetHistory(mario.Id, null, 0, 50).Entries);

        // Stale progress >= 85%: ignored.
        _service.Report(Progress("s1", mario.Id, m1, 90, 100, _time.GetUtcNow().AddMinutes(-2)), stopped: false);
        Assert.Empty(_service.GetHistory(mario.Id, null, 0, 50).Entries);

        // Fresh progress == 85%: recorded.
        _service.Report(Progress("s1", mario.Id, m1, 85, 100), stopped: false);

        // Stale stop >= 80%: ignored.
        _service.Report(Progress("s2", mario.Id, m2, 85, 100, _time.GetUtcNow().AddMinutes(-2)), stopped: true);

        // Fresh stop == 80%: recorded.
        _service.Report(Progress("s2", mario.Id, m2, 80, 100), stopped: true);

        // Fresh stop < 80%: ignored.
        _service.Report(Progress("s3", mario.Id, m3, 79, 100), stopped: true);

        // Completed even with stale check-in and 0 position: recorded.
        _service.Report(Progress("s3", mario.Id, m3, 0, 100, _time.GetUtcNow().AddHours(-1), completed: true), stopped: true);

        // Unknown runtime: < 5 min ignored, == 5 min recorded.
        _service.Report(Progress("s4", mario.Id, m4, TimeSpan.FromMinutes(4.9).Ticks, null), stopped: false);
        _service.Report(Progress("s4", mario.Id, m5, TimeSpan.FromMinutes(5).Ticks, null), stopped: false);

        // Unknown runtime stale progress >= 5 min: ignored.
        _service.Report(Progress("s5", mario.Id, m6, TimeSpan.FromMinutes(10).Ticks, null, _time.GetUtcNow().AddMinutes(-2)), stopped: false);

        var history = _service.GetHistory(mario.Id, null, 0, 50);
        Assert.Equal(4, history.TotalCount);
        Assert.Equal(new[] { m1, m2, m3, m5 }.Select(id => id.ToString("N")).Order(), history.Entries.Select(e => e.ItemId).Order());
    }

    [Fact]
    public void SessionDedupAndRewatchCooldownPreventDuplicates()
    {
        var mario = _server.AddUser("Mario");
        var movie = Guid.NewGuid();
        _library.Visible[(mario.Id, movie)] = Movie(movie, "Dune");

        // Progress records once for (s1, movie).
        _service.Report(Progress("s1", mario.Id, movie, 90, 100), stopped: false);
        _service.Report(Progress("s1", mario.Id, movie, 95, 100), stopped: false);

        // Even after 20 minutes in the same session without stop, session dedup suppresses it.
        _time.Advance(TimeSpan.FromMinutes(20));
        _service.Report(Progress("s1", mario.Id, movie, 99, 100), stopped: false);

        // Stopping that session clears _recorded for s1, does not duplicate.
        _service.Report(Progress("s1", mario.Id, movie, 100, 100, completed: true), stopped: true);
        Assert.Single(_service.GetHistory(mario.Id, null, 0, 50).Entries);

        // New movie: verify 15 min rewatch cooldown across sessions.
        var movie2 = Guid.NewGuid();
        _library.Visible[(mario.Id, movie2)] = Movie(movie2, "Dune 2");
        _service.Report(Progress("s2", mario.Id, movie2, 90, 100), stopped: true);
        _time.Advance(TimeSpan.FromMinutes(5));
        _service.Report(Progress("s3", mario.Id, movie2, 90, 100), stopped: false);
        Assert.Single(_service.GetHistory(mario.Id, null, 0, 50).Entries, e => e.ItemId == movie2.ToString("N"));

        // After 15 min cooldown expires, a new session records a rewatch.
        _time.Advance(TimeSpan.FromMinutes(10));
        _service.Report(Progress("s4", mario.Id, movie2, 90, 100), stopped: false);
        var movie2Entries = _service.GetHistory(mario.Id, null, 0, 50).Entries
            .Where(e => e.ItemId == movie2.ToString("N"))
            .ToList();
        Assert.Equal(2, movie2Entries.Count);
        Assert.All(movie2Entries, e => Assert.Equal(2, e.PlayCount));
    }

    [Fact]
    public void MergesBackfillWithoutDuplicatesAndEmitsNewerManualWatch()
    {
        var mario = _server.AddUser("Mario");
        var loggedOnly = Guid.NewGuid();
        var loggedAndPlayedWithinTolerance = Guid.NewGuid();
        var loggedAndManuallyRewatched = Guid.NewGuid();
        var backfillOnly = Guid.NewGuid();

        var t0 = _time.GetUtcNow();
        _library.Visible[(mario.Id, loggedOnly)] = Movie(loggedOnly, "Unmarked After Log");

        // Record all three logged movies at t0.
        _service.Report(Progress("s1", mario.Id, loggedOnly, 90, 100), stopped: true);
        _service.Report(Progress("s2", mario.Id, loggedAndPlayedWithinTolerance, 90, 100), stopped: true);
        _service.Report(Progress("s3", mario.Id, loggedAndManuallyRewatched, 90, 100), stopped: true);

        _library.Played[mario.Id] =
        [
            // Exactly at +10 min tolerance: NOT strictly newer -> no duplicate.
            Movie(loggedAndPlayedWithinTolerance, "Same Watch", t0 + WatchHistoryService.BackfillTolerance, playCount: 3),
            // Strictly newer than +10 min tolerance -> emit extra jellyfin entry.
            Movie(loggedAndManuallyRewatched, "Rewatched Manually", t0 + WatchHistoryService.BackfillTolerance + TimeSpan.FromSeconds(1), playCount: 2),
            // Backfill only with PlayCount 0 -> emits PlayCount 1.
            Movie(backfillOnly, "Old Watch", t0.AddDays(-5), playCount: 0),
        ];

        var res = _service.GetHistory(mario.Id, null, 0, 50);
        Assert.Equal(5, res.TotalCount);

        var unmarked = Assert.Single(res.Entries, e => e.ItemId == loggedOnly.ToString("N"));
        Assert.Equal("log", unmarked.Source);
        Assert.NotNull(unmarked.EntryId);
        Assert.False(unmarked.IsPlayed);
        Assert.Equal(1, unmarked.PlayCount);

        var same = Assert.Single(res.Entries, e => e.ItemId == loggedAndPlayedWithinTolerance.ToString("N"));
        Assert.Equal("log", same.Source);
        Assert.True(same.IsPlayed);
        Assert.Equal(3, same.PlayCount);

        var both = res.Entries.Where(e => e.ItemId == loggedAndManuallyRewatched.ToString("N")).ToList();
        Assert.Equal(2, both.Count);
        Assert.Equal("jellyfin", both[0].Source);
        Assert.Null(both[0].EntryId);
        Assert.True(both[0].IsPlayed);
        Assert.Equal(2, both[0].PlayCount);
        Assert.Equal("log", both[1].Source);
        Assert.NotNull(both[1].EntryId);

        var bf = Assert.Single(res.Entries, e => e.ItemId == backfillOnly.ToString("N"));
        Assert.Equal("jellyfin", bf.Source);
        Assert.Null(bf.EntryId);
        Assert.True(bf.IsPlayed);
        Assert.Equal(1, bf.PlayCount);

        // Verify null EntryId is omitted when serialized.
        var json = JsonSerializer.Serialize(bf);
        Assert.DoesNotContain("EntryId", json);
        Assert.Contains("\"Source\":\"jellyfin\"", json);
    }

    [Fact]
    public void SkipsDeletedOrHiddenItemsSortsUndatedLastFiltersKindAndPaginates()
    {
        var mario = _server.AddUser("Mario");
        var seriesId = Guid.NewGuid();
        var hidden = Guid.NewGuid();
        var movieDated = Guid.NewGuid();
        var epDated = Guid.NewGuid();
        var undatedB = Guid.NewGuid();
        var undatedA = Guid.NewGuid();

        _service.Report(Progress("s1", mario.Id, hidden, 90, 100), stopped: true);
        _time.Advance(TimeSpan.FromMinutes(1));
        _service.Report(Progress("s2", mario.Id, movieDated, 90, 100), stopped: true);
        _time.Advance(TimeSpan.FromMinutes(1));
        _service.Report(Progress("s3", mario.Id, epDated, 90, 100, kind: "Episode", seriesId: seriesId), stopped: true);

        // hidden is absent from both Played and Visible.
        _library.Visible[(mario.Id, movieDated)] = Movie(movieDated, "Movie 1");
        _library.Visible[(mario.Id, epDated)] = Episode(epDated, "Ep 1", seriesId, "Show", 1, 2);
        _library.Played[mario.Id] =
        [
            Movie(undatedB, "zeta", lastPlayed: null, playCount: 1),
            Movie(undatedA, "Alpha", lastPlayed: null, playCount: 1),
        ];

        var all = _service.GetHistory(mario.Id, "all", 0, 50);
        Assert.Equal(4, all.TotalCount);
        Assert.Equal(
            new[] { epDated, movieDated, undatedA, undatedB }.Select(id => id.ToString("N")),
            all.Entries.Select(e => e.ItemId));

        var moviesOnly = _service.GetHistory(mario.Id, "movie", 0, 50);
        Assert.Equal(3, moviesOnly.TotalCount);
        Assert.All(moviesOnly.Entries, e => Assert.Equal("Movie", e.Kind));

        var episodesOnly = _service.GetHistory(mario.Id, "EPISODE", 0, 50);
        Assert.Single(episodesOnly.Entries);
        Assert.Equal(seriesId.ToString("N"), episodesOnly.Entries[0].SeriesId);

        // Pagination with clamped startIndex and limit.
        var page = _service.GetHistory(mario.Id, null, 1, 2);
        Assert.Equal(4, page.TotalCount);
        Assert.Equal(new[] { movieDated, undatedA }.Select(id => id.ToString("N")), page.Entries.Select(e => e.ItemId));

        var negativeStart = _service.GetHistory(mario.Id, null, -5, 1);
        Assert.Equal(epDated.ToString("N"), Assert.Single(negativeStart.Entries).ItemId);

        var pastEnd = _service.GetHistory(mario.Id, null, 10, 5);
        Assert.Equal(4, pastEnd.TotalCount);
        Assert.Empty(pastEnd.Entries);
    }

    [Fact]
    public void DeleteAndUserIsolationAndCleanupWorkIndependentlyOfActivitySharing()
    {
        var mario = _server.AddUser("Mario");
        var luigi = _server.AddUser("Luigi");
        var movie = Guid.NewGuid();
        _library.Visible[(mario.Id, movie)] = Movie(movie, "Arrival");
        _library.Visible[(luigi.Id, movie)] = Movie(movie, "Arrival");

        // Disable ActivityBook sharing for Mario: watch history still records.
        var activityBook = new ActivityBook();
        activityBook.SetShare(mario.Id, false);
        Assert.False(activityBook.Shares(mario.Id));

        // Leave s-mario open, then remove s-luigi from sessions.
        _server.AddSession("s-mario", mario);
        _service.Report(Progress("s-mario", mario.Id, movie, 90, 100), stopped: false);
        _service.Report(Progress("s-luigi", luigi.Id, movie, 90, 100), stopped: false);

        var marioEntry = Assert.Single(_service.GetHistory(mario.Id, null, 0, 50).Entries);
        var luigiEntry = Assert.Single(_service.GetHistory(luigi.Id, null, 0, 50).Entries);

        // Mario cannot delete Luigi's entry.
        Assert.False(_service.RemoveEntry(mario.Id, luigiEntry.EntryId!));
        Assert.Single(_service.GetHistory(luigi.Id, null, 0, 50).Entries);

        // Deleting Luigi user cleans up Luigi's entries and dead session tracking.
        _server.Users.Remove(luigi.Id);
        Assert.Equal(1, _service.Cleanup());
        Assert.Empty(_store.Load().Entries(luigi.Id));

        // Re-adding Luigi with same id can record immediately because dead session s-luigi was cleared from _recorded.
        _server.Users[luigi.Id] = luigi;
        _service.Report(Progress("s-luigi", luigi.Id, movie, 90, 100), stopped: false);
        Assert.Single(_service.GetHistory(luigi.Id, null, 0, 50).Entries);

        // Mario removes own item.
        Assert.Equal(1, _service.RemoveItem(mario.Id, movie));
        Assert.Empty(_service.GetHistory(mario.Id, null, 0, 50).Entries);
        Assert.False(_service.RemoveEntry(mario.Id, marioEntry.EntryId!));
        Assert.Single(_service.GetHistory(luigi.Id, null, 0, 50).Entries);
    }

    private sealed class FakeWatchHistoryLibrary : IWatchHistoryLibrary
    {
        public Dictionary<Guid, List<PlayedLibraryItem>> Played { get; } = [];
        public Dictionary<(Guid UserId, Guid ItemId), PlayedLibraryItem> Visible { get; } = [];

        public IReadOnlyList<PlayedLibraryItem> GetPlayedItems(Guid userId) =>
            Played.GetValueOrDefault(userId) ?? [];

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
