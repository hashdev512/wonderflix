using System.Text.Json;
using Jellyfin.Plugin.WonderFlixWatchParty.Hub;
using Xunit;

namespace Jellyfin.Plugin.WonderFlixWatchParty.Tests;

public class WatchHistoryBookTests
{
    private static readonly DateTimeOffset Now = new(2026, 12, 19, 18, 0, 0, TimeSpan.Zero);
    private static readonly TimeSpan Cooldown = TimeSpan.FromMinutes(15);

    [Fact]
    public void RecordSuppressesDuplicatesWithinCooldownAndAllowsRewatchAfter()
    {
        var book = new WatchHistoryBook();
        var user = Guid.NewGuid();
        var movie = Guid.NewGuid();

        Assert.True(book.Record(user, movie, "Movie", null, Now, 7_200_000_0000, Cooldown));
        Assert.False(book.Record(user, movie, "Movie", null, Now.AddMinutes(14), 7_200_000_0000, Cooldown));
        Assert.False(book.Record(user, movie, "Movie", null, Now.AddMinutes(-10), 7_200_000_0000, Cooldown));
        Assert.True(book.Record(user, movie, "Movie", null, Now.AddMinutes(15), 7_200_000_0000, Cooldown));

        var entries = book.Entries(user);
        Assert.Equal(2, entries.Count);
        Assert.NotEqual(entries[0].Id, entries[1].Id);
        Assert.All(entries, e => Assert.Equal(32, e.Id.Length));
    }

    [Fact]
    public void OverMaxEntriesPerUserDropsOldest()
    {
        var book = new WatchHistoryBook();
        var user = Guid.NewGuid();
        var oldestItem = Guid.NewGuid();

        Assert.True(book.Record(user, oldestItem, "Movie", null, Now, null, Cooldown));
        for (var i = 1; i <= WatchHistoryBook.MaxEntriesPerUser; i++)
        {
            book.Record(user, Guid.NewGuid(), "Movie", null, Now.AddSeconds(i), null, Cooldown);
        }

        var entries = book.Entries(user);
        Assert.Equal(WatchHistoryBook.MaxEntriesPerUser, entries.Count);
        Assert.DoesNotContain(entries, e => e.ItemId == oldestItem);
    }

    [Fact]
    public void RemoveEntryOnlyRemovesIfOwnedByUser()
    {
        var book = new WatchHistoryBook();
        var mario = Guid.NewGuid();
        var luigi = Guid.NewGuid();
        book.Record(mario, Guid.NewGuid(), "Movie", null, Now, null, Cooldown);
        var entryId = Assert.Single(book.Entries(mario)).Id;

        Assert.False(book.RemoveEntry(luigi, entryId));
        Assert.Single(book.Entries(mario));

        Assert.True(book.RemoveEntry(mario, entryId.ToUpperInvariant()));
        Assert.Empty(book.Entries(mario));
        Assert.False(book.RemoveEntry(mario, entryId));
    }

    [Fact]
    public void RemoveItemRemovesAllEntriesForThatUserAndItem()
    {
        var book = new WatchHistoryBook();
        var mario = Guid.NewGuid();
        var luigi = Guid.NewGuid();
        var movie = Guid.NewGuid();
        var other = Guid.NewGuid();

        book.Record(mario, movie, "Movie", null, Now, null, Cooldown);
        book.Record(mario, movie, "Movie", null, Now.AddHours(2), null, Cooldown);
        book.Record(mario, other, "Movie", null, Now.AddHours(3), null, Cooldown);
        book.Record(luigi, movie, "Movie", null, Now, null, Cooldown);

        Assert.Equal(2, book.RemoveItem(mario, movie));
        Assert.Equal(0, book.RemoveItem(mario, movie));
        Assert.Equal(other, Assert.Single(book.Entries(mario)).ItemId);
        Assert.Equal(movie, Assert.Single(book.Entries(luigi)).ItemId);
    }

    [Fact]
    public void PruneDeletedUsersRemovesOnlyMissingUsersWithoutExpiry()
    {
        var book = new WatchHistoryBook();
        var mario = Guid.NewGuid();
        var gone = Guid.NewGuid();
        var veryOld = Now.AddYears(-3);

        book.Record(mario, Guid.NewGuid(), "Movie", null, veryOld, null, Cooldown);
        book.Record(gone, Guid.NewGuid(), "Episode", Guid.NewGuid(), Now, null, Cooldown);
        book.Record(gone, Guid.NewGuid(), "Movie", null, Now.AddHours(1), null, Cooldown);

        Assert.Equal(2, book.PruneDeletedUsers(id => id == mario));
        Assert.Single(book.Entries(mario));
        Assert.Empty(book.Entries(gone));
        Assert.Equal(0, book.PruneDeletedUsers(id => id == mario));
    }

    [Fact]
    public void FileRoundTripsWithSeriesAndDurationAndPreservesOldEntries()
    {
        var book = new WatchHistoryBook();
        var user = Guid.NewGuid();
        var movie = Guid.NewGuid();
        var episode = Guid.NewGuid();
        var series = Guid.NewGuid();

        book.Record(user, movie, "Movie", null, Now.AddYears(-2), 0, Cooldown);
        book.Record(user, episode, "Episode", series, Now, 2_700_000_0000, Cooldown);

        var file = book.ToFile();
        var copy = WatchHistoryBook.FromFile(JsonSerializer.Deserialize<WatchHistoryFile>(JsonSerializer.Serialize(file))!);
        var entries = copy.Entries(user);

        Assert.Equal(2, entries.Count);
        var ep = Assert.Single(entries, e => e.ItemId == episode);
        Assert.Equal("Episode", ep.Kind);
        Assert.Equal(series, ep.SeriesId);
        Assert.Equal(2_700_000_0000, ep.DurationTicks);
        var mv = Assert.Single(entries, e => e.ItemId == movie);
        Assert.Equal("Movie", mv.Kind);
        Assert.Null(mv.SeriesId);
        Assert.Null(mv.DurationTicks);
    }

    [Theory]
    [InlineData("{\"Users\":{\"bad\":[]}}")]
    [InlineData("{\"Users\":{\"0f8fad5bd9cb469fa16570867728950e\":null}}")]
    [InlineData("{\"Users\":{\"0f8fad5bd9cb469fa16570867728950e\":[null]}}")]
    [InlineData("{\"Users\":{\"0f8fad5bd9cb469fa16570867728950e\":[{\"Id\":\"\",\"ItemId\":\"0f8fad5bd9cb469fa16570867728950e\",\"Kind\":\"Movie\"}]}}")]
    [InlineData("{\"Users\":{\"0f8fad5bd9cb469fa16570867728950e\":[{\"Id\":\"abc\",\"ItemId\":\"bad\",\"Kind\":\"Movie\"}]}}")]
    [InlineData("{\"Users\":{\"0f8fad5bd9cb469fa16570867728950e\":[{\"Id\":\"abc\",\"ItemId\":\"0f8fad5bd9cb469fa16570867728950e\",\"Kind\":\"Audio\"}]}}")]
    [InlineData("{\"Users\":{\"0f8fad5bd9cb469fa16570867728950e\":[{\"Id\":\"abc\",\"ItemId\":\"0f8fad5bd9cb469fa16570867728950e\",\"Kind\":\"Episode\",\"SeriesId\":\"bad\"}]}}")]
    public void ABrokenFileThrowsFormatException(string json) =>
        Assert.Throws<FormatException>(() => WatchHistoryBook.FromFile(JsonSerializer.Deserialize<WatchHistoryFile>(json)!));
}
