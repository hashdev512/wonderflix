using Jellyfin.Plugin.WonderFlixWatchParty.Space;
using Xunit;

namespace Jellyfin.Plugin.WonderFlixWatchParty.Tests;

public class SeedRuleTests
{
    private static readonly SeedSettings Settings = new(["itatorrents.xyz", "shareisland.org"], 10.0, 30);

    private static readonly DateTimeOffset Now = DateTimeOffset.Parse("2026-10-30T12:00:00Z");

    private static TorrentFacts Torrent(string host, double ratio, long seedingSeconds, double progress = 1) =>
        new("abc", "name", host, 1_000, progress, ratio, seedingSeconds);

    [Fact]
    public void AnUnprotectedTorrentGoesNow()
    {
        var verdict = SeedRule.Check(Torrent("tracker.example.org", 0.1, 0), Settings, Now);

        Assert.True(verdict.CanRemoveNow);
        Assert.Null(verdict.ExpectedAt);
    }

    [Fact]
    public void AProtectedTorrentWaitsForThirtyDays()
    {
        var verdict = SeedRule.Check(Torrent("itatorrents.xyz", 3, 10 * 86_400), Settings, Now);

        Assert.False(verdict.CanRemoveNow);
        Assert.Equal(DateTimeOffset.Parse("2026-11-19T12:00:00Z"), verdict.ExpectedAt);
    }

    [Fact]
    public void RatioTenFreesAProtectedTorrent()
    {
        var verdict = SeedRule.Check(Torrent("shareisland.org", 10, 86_400), Settings, Now);

        Assert.True(verdict.CanRemoveNow);
    }

    [Fact]
    public void ThirtyDaysFreeAProtectedTorrent()
    {
        var verdict = SeedRule.Check(Torrent("shareisland.org", 0.5, 2_592_000), Settings, Now);

        Assert.True(verdict.CanRemoveNow);
    }

    // Ore fa, rispetto a Now: il download è finito (o il torrent è stato aggiunto) allora.
    private static long HoursAgo(int hours) => Now.AddHours(-hours).ToUnixTimeSeconds();

    private static long Effective(TimeSpan seeding, long completionOn, long addedOn) =>
        SeedRule.EffectiveSeedingSeconds(
            new QbitTorrent { SeedingTime = (long)seeding.TotalSeconds, CompletionOn = completionOn, AddedOn = addedOn }, Now);

    [Fact]
    public void AClockJumpDoesNotCountAsSeed() =>
        Assert.Equal(9 * 3600, Effective(TimeSpan.FromDays(152), HoursAgo(9), HoursAgo(12)));

    [Fact]
    public void ANormalSeedingTimeStaysAsItIs() =>
        Assert.Equal(20 * 86_400, Effective(TimeSpan.FromDays(20), HoursAgo(25 * 24), HoursAgo(26 * 24)));

    [Theory]
    [InlineData(-1)]
    [InlineData(0)]
    [InlineData(86_400)]
    [InlineData(4_294_967_295)]
    public void WithoutACompletionTheAddedDateCounts(long unset) =>
        Assert.Equal(12 * 3600, Effective(TimeSpan.FromDays(152), unset, HoursAgo(12)));

    [Theory]
    [InlineData(-1)]
    [InlineData(0)]
    [InlineData(86_400)]
    [InlineData(4_294_967_295)]
    public void WithoutAnyDateTheSeedingTimeStaysAsItIs(long unset) =>
        Assert.Equal(152 * 86_400, Effective(TimeSpan.FromDays(152), unset, unset));

    [Fact]
    public void ADateInTheFutureGivesNoSeed()
    {
        Assert.Equal(0, Effective(TimeSpan.FromDays(40), HoursAgo(-24), HoursAgo(12)));
        Assert.Equal(0, Effective(TimeSpan.FromDays(40), -1, HoursAgo(-24)));
    }

    [Fact]
    public void ASubdomainIsProtected()
    {
        Assert.True(SeedRule.IsProtected("tracker.itatorrents.xyz", Settings.ProtectedDomains));
        Assert.True(SeedRule.IsProtected("ITATORRENTS.xyz", Settings.ProtectedDomains));
        Assert.False(SeedRule.IsProtected("notitatorrents.xyz", Settings.ProtectedDomains));
    }

    [Fact]
    public void ADownloadingTorrentIsNeverRemovable()
    {
        var verdict = SeedRule.Check(Torrent("tracker.example.org", 0.1, 0, progress: 0.99), Settings, Now);

        Assert.False(verdict.CanRemoveNow);
        Assert.Null(verdict.ExpectedAt);
    }

    [Fact]
    public void HostOfReadsTheAnnounceUrl()
    {
        Assert.Equal("shareisland.org", SeedRule.HostOf("https://ShareIsland.org/announce/abc"));
        Assert.Equal("", SeedRule.HostOf(null));
        Assert.Equal("", SeedRule.HostOf("non un url"));
    }
}
