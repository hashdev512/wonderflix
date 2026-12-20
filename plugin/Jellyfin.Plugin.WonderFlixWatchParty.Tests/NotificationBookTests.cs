using System.Text.Json;
using Jellyfin.Plugin.WonderFlixWatchParty.Push;
using Xunit;

namespace Jellyfin.Plugin.WonderFlixWatchParty.Tests;

public class NotificationBookTests
{
    private static readonly Guid Mario = Guid.NewGuid();
    private static readonly Guid Anna = Guid.NewGuid();

    private static PushSubscription Sub(Guid user, string endpoint, string auth = "a") =>
        new() { UserId = user, Endpoint = endpoint, P256dh = "p", Auth = auth, DeviceId = "d", Language = "it" };

    [Fact]
    public void Book_UpsertReplacesSameEndpointAndUser()
    {
        var book = new NotificationBook();
        book.Upsert(Sub(Mario, "https://push/1", "vecchia"));
        book.Upsert(Sub(Mario, "https://push/1", "nuova"));

        Assert.Equal("nuova", Assert.Single(book.For(Mario)).Auth);
    }

    [Fact]
    public void Book_SameEndpointTwoUsersAreTwoSubscriptions()
    {
        var book = new NotificationBook();
        book.Upsert(Sub(Mario, "https://push/1"));
        book.Upsert(Sub(Anna, "https://push/1"));

        Assert.Single(book.For(Mario));
        Assert.Single(book.For(Anna));

        Assert.True(book.Remove(Mario, "https://push/1"));
        Assert.Empty(book.For(Mario));
        Assert.Single(book.For(Anna));
        Assert.False(book.Remove(Mario, "https://push/1"));
    }

    [Fact]
    public void Book_RemoveEndpointRemovesItForEveryone()
    {
        var book = new NotificationBook();
        book.Upsert(Sub(Mario, "https://push/1"));
        book.Upsert(Sub(Anna, "https://push/1"));
        book.Upsert(Sub(Anna, "https://push/2"));

        Assert.True(book.RemoveEndpoint("https://push/1"));

        Assert.Empty(book.For(Mario));
        Assert.Equal("https://push/2", Assert.Single(book.For(Anna)).Endpoint);
        Assert.False(book.RemoveEndpoint("https://push/1"));
    }

    [Fact]
    public void Book_TypesAreEnabledUntilSwitchedOff()
    {
        var book = new NotificationBook();

        Assert.True(book.IsEnabled(Mario, "Invite"));
        Assert.True(book.SetEnabled(Mario, "Invite", false));
        Assert.False(book.SetEnabled(Mario, "Invite", false));
        Assert.False(book.IsEnabled(Mario, "Invite"));
        Assert.True(book.IsEnabled(Anna, "Invite"));
        Assert.True(book.SetEnabled(Mario, "Invite", true));
        Assert.False(book.SetEnabled(Mario, "Invite", true));
        Assert.True(book.IsEnabled(Mario, "Invite"));
    }

    [Fact]
    public void Book_BeyondTheCapDropsTheUsersOldest()
    {
        var book = new NotificationBook();
        var start = new DateTimeOffset(2026, 10, 31, 12, 0, 0, TimeSpan.Zero);
        book.Upsert(Sub(Anna, "https://push/anna"));
        for (var i = 0; i <= NotificationBook.MaxPerUser; i++)
        {
            var sub = Sub(Mario, $"https://push/{i}");
            // La 0 è la più vecchia ma arriva per seconda: conta CreatedAt, non l'ordine.
            sub.CreatedAt = start.AddMinutes(i == 0 ? -1 : i == 1 ? -2 : i);
            book.Upsert(sub);
        }

        var mine = book.For(Mario);
        Assert.Equal(NotificationBook.MaxPerUser, mine.Count);
        Assert.DoesNotContain(mine, s => s.Endpoint == "https://push/1");
        Assert.Single(book.For(Anna));
    }

    [Fact]
    public void Book_PruneDropsSubscriptionsAndPreferencesOfMissingUsers()
    {
        var book = new NotificationBook();
        book.Upsert(Sub(Mario, "https://push/1"));
        book.Upsert(Sub(Mario, "https://push/2"));
        book.Upsert(Sub(Anna, "https://push/3"));
        book.SetEnabled(Mario, "Invite", false);

        Assert.Equal(2, book.Prune(user => user == Anna));

        Assert.Empty(book.For(Mario));
        Assert.Single(book.For(Anna));
        Assert.True(book.IsEnabled(Mario, "Invite"));
    }

    private static FcmSubscription FcmSub(Guid user, string token, string deviceId = "d", string language = "it") =>
        new() { UserId = user, Token = token, DeviceId = deviceId, Language = language };

    [Fact]
    public void Book_UpsertFcmReplacesSameTokenAndUser()
    {
        var book = new NotificationBook();
        book.UpsertFcm(FcmSub(Mario, "fcm-token-1", "old-device", "en"));
        book.UpsertFcm(FcmSub(Mario, "fcm-token-1", "new-device", "it"));

        var sub = Assert.Single(book.FcmFor(Mario));
        Assert.Equal("new-device", sub.DeviceId);
        Assert.Equal("it", sub.Language);
    }

    [Fact]
    public void Book_SameFcmTokenTwoUsersAreTwoSubscriptionsAndRemoveUsesIdentity()
    {
        var book = new NotificationBook();
        var marioFirst = FcmSub(Mario, "shared-token", "m1");
        var annaSub = FcmSub(Anna, "shared-token", "a1");
        book.UpsertFcm(marioFirst);
        book.UpsertFcm(annaSub);

        Assert.Single(book.FcmFor(Mario));
        Assert.Single(book.FcmFor(Anna));

        // Replacing with a new instance prevents removing the replacement via the old reference.
        var marioReplacement = FcmSub(Mario, "shared-token", "m2");
        book.UpsertFcm(marioReplacement);
        Assert.False(book.RemoveFcm(marioFirst));
        Assert.Equal("m2", Assert.Single(book.FcmFor(Mario)).DeviceId);

        Assert.True(book.RemoveFcm(marioReplacement));
        Assert.Empty(book.FcmFor(Mario));
        Assert.Single(book.FcmFor(Anna));

        Assert.False(book.RemoveFcm(Mario, "shared-token"));
        Assert.True(book.RemoveFcm(Anna, "shared-token"));
        Assert.Empty(book.FcmFor(Anna));
        Assert.False(book.RemoveFcm(Anna, "shared-token"));
    }

    [Fact]
    public void Book_FcmBeyondTheCapDropsTheUsersOldest()
    {
        var book = new NotificationBook();
        var start = new DateTimeOffset(2026, 10, 31, 12, 0, 0, TimeSpan.Zero);
        book.UpsertFcm(FcmSub(Anna, "anna-token"));
        for (var i = 0; i <= NotificationBook.MaxPerUser; i++)
        {
            var sub = FcmSub(Mario, $"mario-token-{i}");
            // Token 1 is the oldest by CreatedAt even though token 0 is added first.
            sub.CreatedAt = start.AddMinutes(i == 0 ? -1 : i == 1 ? -2 : i);
            book.UpsertFcm(sub);
        }

        var mine = book.FcmFor(Mario);
        Assert.Equal(NotificationBook.MaxPerUser, mine.Count);
        Assert.DoesNotContain(mine, s => s.Token == "mario-token-1");
        Assert.Single(book.FcmFor(Anna));
    }

    [Fact]
    public void Book_PruneDropsBothWebPushAndFcmSubscriptionsAndReturnsCombinedCount()
    {
        var book = new NotificationBook();
        book.Upsert(Sub(Mario, "https://push/1"));
        book.Upsert(Sub(Mario, "https://push/2"));
        book.UpsertFcm(FcmSub(Mario, "mario-fcm-1"));
        book.Upsert(Sub(Anna, "https://push/3"));
        book.UpsertFcm(FcmSub(Anna, "anna-fcm-1"));
        book.SetEnabled(Mario, "Invite", false);

        Assert.Equal(3, book.Prune(user => user == Anna));

        Assert.Empty(book.For(Mario));
        Assert.Empty(book.FcmFor(Mario));
        Assert.Single(book.For(Anna));
        Assert.Single(book.FcmFor(Anna));
        Assert.True(book.IsEnabled(Mario, "Invite"));
    }

    [Fact]
    public void Book_LegacyJsonWithoutOrNullFcmSubscriptionsLoadsCleanly()
    {
        var withoutField = $$"""
            {
              "Version": 1,
              "Subscriptions": [
                { "UserId": "{{Mario}}", "Endpoint": "https://push/1", "P256dh": "p", "Auth": "a", "DeviceId": "d", "Language": "it" }
              ],
              "Disabled": { "{{Mario:N}}": ["Invite"] }
            }
            """;
        var withNull = $$"""
            {
              "Version": 1,
              "Subscriptions": [
                { "UserId": "{{Mario}}", "Endpoint": "https://push/1", "P256dh": "p", "Auth": "a", "DeviceId": "d", "Language": "it" }
              ],
              "FcmSubscriptions": null,
              "Disabled": { "{{Mario:N}}": ["Invite"] }
            }
            """;

        foreach (var json in new[] { withoutField, withNull })
        {
            var file = JsonSerializer.Deserialize<NotificationFile>(json)!;
            var book = NotificationBook.FromFile(file);

            Assert.Single(book.For(Mario));
            Assert.Empty(book.FcmFor(Mario));
            Assert.False(book.IsEnabled(Mario, "Invite"));
        }
    }

    [Fact]
    public void Book_FromFileRejectsNullFcmSubscription()
    {
        var file = new NotificationFile { FcmSubscriptions = [null] };
        Assert.Throws<FormatException>(() => NotificationBook.FromFile(file));
    }

    [Fact]
    public void Book_FromFileRejectsFcmSubscriptionWithEmptyUserId()
    {
        var file = new NotificationFile { FcmSubscriptions = [FcmSub(Guid.Empty, "token-1")] };
        Assert.Throws<FormatException>(() => NotificationBook.FromFile(file));
    }

    [Theory]
    [InlineData("")]
    [InlineData("   ")]
    [InlineData("\t")]
    public void Book_FromFileRejectsFcmSubscriptionWithBlankToken(string token)
    {
        var file = new NotificationFile { FcmSubscriptions = [FcmSub(Mario, token)] };
        Assert.Throws<FormatException>(() => NotificationBook.FromFile(file));
    }

    [Fact]
    public void Book_FcmSubscriptionsRoundTripViaToFileAndJson()
    {
        var createdAt = new DateTimeOffset(2026, 12, 20, 10, 30, 0, TimeSpan.Zero);
        var book = new NotificationBook();
        book.UpsertFcm(new FcmSubscription
        {
            UserId = Mario,
            Token = "fcm-token-roundtrip",
            DeviceId = "android-pixel-9",
            Language = "it",
            CreatedAt = createdAt,
        });

        var json = JsonSerializer.Serialize(book.ToFile());
        var loaded = NotificationBook.FromFile(JsonSerializer.Deserialize<NotificationFile>(json)!);

        var sub = Assert.Single(loaded.FcmFor(Mario));
        Assert.Equal(Mario, sub.UserId);
        Assert.Equal("fcm-token-roundtrip", sub.Token);
        Assert.Equal("android-pixel-9", sub.DeviceId);
        Assert.Equal("it", sub.Language);
        Assert.Equal(createdAt, sub.CreatedAt);
    }
}
