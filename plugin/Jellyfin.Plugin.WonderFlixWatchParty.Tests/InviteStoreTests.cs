using Jellyfin.Plugin.WonderFlixWatchParty.Invites;
using Jellyfin.Plugin.WonderFlixWatchParty.Server;
using Microsoft.Extensions.Logging;
using Microsoft.Extensions.Logging.Abstractions;
using Xunit;

namespace Jellyfin.Plugin.WonderFlixWatchParty.Tests;

public sealed class InviteStoreTests : IDisposable
{
    private static readonly Guid InviteId1 = Guid.Parse("11111111-1111-1111-1111-111111111111");
    private static readonly Guid InviteId2 = Guid.Parse("22222222-2222-2222-2222-222222222222");
    private static readonly Guid UserId1 = Guid.Parse("aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa");
    private static readonly Guid UserId2 = Guid.Parse("bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb");
    private static readonly Guid TemplateId = Guid.Parse("cccccccc-cccc-cccc-cccc-cccccccccccc");
    private static readonly Guid DefaultTemplateId = Guid.Parse("dddddddd-dddd-dddd-dddd-dddddddddddd");
    private static readonly DateTimeOffset Now = new(2026, 12, 19, 12, 0, 0, TimeSpan.Zero);

    private readonly TempFolder _folder = new();

    public void Dispose() => _folder.Dispose();

    private InviteStore Store(ILogger<InviteStore>? logger = null) =>
        new(_folder.InvitesFile, logger ?? NullLogger<InviteStore>.Instance);

    private InviteRegistry Registry(InviteStore? store = null) =>
        new(store ?? Store(), NullLogger<InviteRegistry>.Instance);

    private static InviteRecord MakeInvite(
        Guid id,
        string code,
        string? label = "Amici",
        DateTimeOffset? createdAt = null,
        DateTimeOffset? expiresAt = null,
        int? maxUses = null,
        int? userDurationMinutes = null,
        Guid? templateUserId = null,
        bool revoked = false) => new()
        {
            Id = id,
            Code = code,
            Label = label,
            CreatedAt = createdAt ?? Now,
            ExpiresAt = expiresAt,
            MaxUses = maxUses,
            Uses = 0,
            UserDurationMinutes = userDurationMinutes,
            TemplateUserId = templateUserId,
            Revoked = revoked,
            RedeemedBy = [],
        };

    // --- InviteRules ---

    [Fact]
    public void GenerateCodeUsesExpectedAlphabetAndLength()
    {
        var seen = new HashSet<string>(StringComparer.Ordinal);
        for (var i = 0; i < 50; i++)
        {
            var code = InviteRules.GenerateCode();
            Assert.Equal(InviteRules.RandomCodeLength, code.Length);
            Assert.All(code, ch => Assert.Contains(ch, InviteRules.RandomAlphabet));
            Assert.Equal(code, InviteRules.CleanSlug(code));
            seen.Add(code);
        }

        Assert.True(seen.Count > 45);
    }

    [Theory]
    [InlineData("abc", "abc")]
    [InlineData("  Friends_2026-vip  ", "Friends_2026-vip")]
    [InlineData("a12", "a12")]
    [InlineData("ab", null)]
    [InlineData("", null)]
    [InlineData("   ", null)]
    [InlineData(null, null)]
    [InlineData("-leading", null)]
    [InlineData("_leading", null)]
    [InlineData("has space", null)]
    [InlineData("bad!char", null)]
    [InlineData("abc\ndef", null)]
    public void CleanSlugValidatesFormat(string? raw, string? expected) =>
        Assert.Equal(expected, InviteRules.CleanSlug(raw));

    [Fact]
    public void CleanSlugEnforcesMaximumLength()
    {
        var valid64 = new string('a', 64);
        var invalid65 = new string('a', 65);
        Assert.Equal(valid64, InviteRules.CleanSlug(valid64));
        Assert.Null(InviteRules.CleanSlug(invalid65));
    }

    [Fact]
    public void TryCleanLabelTrimsAndEnforcesLimit()
    {
        Assert.True(InviteRules.TryCleanLabel(null, out var nullValue));
        Assert.Null(nullValue);

        Assert.True(InviteRules.TryCleanLabel("   ", out var emptyValue));
        Assert.Null(emptyValue);

        Assert.True(InviteRules.TryCleanLabel("  Famiglia  ", out var trimmed));
        Assert.Equal("Famiglia", trimmed);

        var max = new string('x', InviteRules.MaxLabelLength);
        Assert.True(InviteRules.TryCleanLabel(max, out var maxOut));
        Assert.Equal(max, maxOut);

        Assert.False(InviteRules.TryCleanLabel(new string('x', InviteRules.MaxLabelLength + 1), out _));
    }

    [Theory]
    [InlineData(null, true, "")]
    [InlineData("   ", true, "")]
    [InlineData("https://wonderflix.example/wonderflix/", true, "https://wonderflix.example/wonderflix")]
    [InlineData("https://wonderflix.example/wonderflix/?foo=1#bar", true, "https://wonderflix.example/wonderflix")]
    [InlineData("http://localhost:8096/wonderflix///", true, "http://localhost:8096/wonderflix")]
    [InlineData("https://wonderflix.example/", true, "https://wonderflix.example")]
    [InlineData("javascript:alert(1)", false, "")]
    [InlineData("data:text/html,hi", false, "")]
    [InlineData("ftp://wonderflix.example", false, "")]
    [InlineData("/wonderflix", false, "")]
    [InlineData("not a url", false, "")]
    public void CleanPublicUrlNormalizesAndRejectsUnsafeSchemes(string? raw, bool expectedOk, string expectedUrl)
    {
        var ok = InviteRules.CleanPublicUrl(raw, out var cleaned);
        Assert.Equal(expectedOk, ok);
        Assert.Equal(expectedUrl, cleaned);
    }

    [Fact]
    public void ParseTemplateUserIdHandlesEmptyValidAndInvalidValues()
    {
        Assert.True(InviteRules.ParseTemplateUserId(null, out var empty1));
        Assert.Null(empty1);

        Assert.True(InviteRules.ParseTemplateUserId("  ", out var empty2));
        Assert.Null(empty2);

        Assert.True(InviteRules.ParseTemplateUserId(TemplateId.ToString("D"), out var dashed));
        Assert.Equal(TemplateId, dashed);

        Assert.True(InviteRules.ParseTemplateUserId(TemplateId.ToString("N"), out var noDash));
        Assert.Equal(TemplateId, noDash);

        Assert.False(InviteRules.ParseTemplateUserId(Guid.Empty.ToString(), out var zero));
        Assert.Null(zero);

        Assert.False(InviteRules.ParseTemplateUserId("not-a-guid", out var bad));
        Assert.Null(bad);
    }

    [Fact]
    public void NumericBoundsAndClampBehaveAsSpecified()
    {
        Assert.Equal(0, InviteRules.ClampWarningHours(-5));
        Assert.Equal(24, InviteRules.ClampWarningHours(24));
        Assert.Equal(168, InviteRules.ClampWarningHours(500));

        Assert.True(InviteRules.IsValidMaxUses(null));
        Assert.True(InviteRules.IsValidMaxUses(1));
        Assert.True(InviteRules.IsValidMaxUses(10000));
        Assert.False(InviteRules.IsValidMaxUses(0));
        Assert.False(InviteRules.IsValidMaxUses(10001));

        Assert.True(InviteRules.IsValidDurationMinutes(null));
        Assert.True(InviteRules.IsValidDurationMinutes(5));
        Assert.True(InviteRules.IsValidDurationMinutes(5256000));
        Assert.False(InviteRules.IsValidDurationMinutes(4));
        Assert.False(InviteRules.IsValidDurationMinutes(5256001));
    }

    [Fact]
    public void ComputeStatusFollowsPrecedence()
    {
        var revoked = MakeInvite(InviteId1, "revoked1", expiresAt: Now.AddMinutes(-1), maxUses: 1, revoked: true);
        revoked.Uses = 1;
        Assert.Equal("Revoked", InviteRules.ComputeStatus(revoked, inFlightUses: 1, Now));

        var expired = MakeInvite(InviteId1, "expired1", expiresAt: Now, maxUses: 1, revoked: false);
        expired.Uses = 1;
        Assert.Equal("Expired", InviteRules.ComputeStatus(expired, inFlightUses: 0, Now));

        var exhaustedByFlight = MakeInvite(InviteId1, "exhausted1", expiresAt: Now.AddMinutes(10), maxUses: 2);
        exhaustedByFlight.Uses = 1;
        Assert.Equal("Exhausted", InviteRules.ComputeStatus(exhaustedByFlight, inFlightUses: 1, Now));

        var active = MakeInvite(InviteId1, "active1", expiresAt: Now.AddMinutes(10), maxUses: 2);
        active.Uses = 1;
        Assert.Equal("Active", InviteRules.ComputeStatus(active, inFlightUses: 0, Now));
    }

    // --- InviteStore ---

    [Fact]
    public void MissingFileLoadsEmpty()
    {
        var file = Store().Load();
        Assert.Equal(InviteFile.CurrentVersion, file.Version);
        Assert.Empty(file.Invites!);
        Assert.Empty(file.Users!);
    }

    [Fact]
    public void InvitesAndUsersSurviveAtomicSaveWithNFormatKeys()
    {
        var store = Store();
        var invite = MakeInvite(InviteId1, "friends-2026", "Gruppo", Now, Now.AddDays(7), maxUses: 3, userDurationMinutes: 120, templateUserId: TemplateId);
        invite.Uses = 1;
        invite.RedeemedBy.Add(new InviteRedemption { UserId = UserId1, Username = "alice", RedeemedAt = Now.AddMinutes(5) });

        store.Save(new InviteFile
        {
            Invites = new Dictionary<string, InviteRecord?> { [InviteId1.ToString("D")] = invite },
            Users = new Dictionary<string, UserExpiryRecord?>
            {
                [UserId1.ToString("D")] = new UserExpiryRecord
                {
                    UserId = UserId1,
                    ExpiresAt = Now.AddMinutes(125),
                    InviteLabel = "Gruppo",
                    Language = "it",
                    WarningSentAt = Now.AddMinutes(10),
                    AdminWarningSentAt = Now.AddMinutes(11),
                },
            },
        });

        var text = File.ReadAllText(_folder.InvitesFile);
        Assert.Contains(InviteId1.ToString("N"), text);
        Assert.Contains(UserId1.ToString("N"), text);
        Assert.False(File.Exists(_folder.InvitesFile + ".tmp"));

        var loaded = store.Load();
        var loadedInvite = Assert.Single(loaded.Invites!).Value!;
        Assert.Equal(InviteId1, loadedInvite.Id);
        Assert.Equal("friends-2026", loadedInvite.Code);
        Assert.Equal(1, loadedInvite.Uses);
        Assert.Equal("alice", Assert.Single(loadedInvite.RedeemedBy).Username);

        var loadedUser = Assert.Single(loaded.Users!).Value!;
        Assert.Equal(UserId1, loadedUser.UserId);
        Assert.Equal("it", loadedUser.Language);
        Assert.Equal(Now.AddMinutes(10), loadedUser.WarningSentAt);
        Assert.Equal(Now.AddMinutes(11), loadedUser.AdminWarningSentAt);
    }

    [Theory]
    [InlineData("non json")]
    [InlineData("null")]
    [InlineData("""{"Version":1,"Invites":{"bad-guid":{}},"Users":{}}""")]
    [InlineData("""{"Version":1,"Invites":{"00000000000000000000000000000000":{"Id":"00000000-0000-0000-0000-000000000000","Code":"valid1"}},"Users":{}}""")]
    [InlineData("""{"Version":1,"Invites":{"11111111111111111111111111111111":{"Id":"22222222-2222-2222-2222-222222222222","Code":"valid1"}},"Users":{}}""")]
    [InlineData("""{"Version":1,"Invites":{"11111111111111111111111111111111":{"Id":"11111111-1111-1111-1111-111111111111","Code":"x"}},"Users":{}}""")]
    [InlineData("""{"Version":1,"Invites":{"11111111111111111111111111111111":{"Id":"11111111-1111-1111-1111-111111111111","Code":"valid1","Uses":-1}},"Users":{}}""")]
    [InlineData("""{"Version":1,"Invites":{"11111111111111111111111111111111":{"Id":"11111111-1111-1111-1111-111111111111","Code":"valid1","TemplateUserId":"00000000-0000-0000-0000-000000000000"}},"Users":{}}""")]
    [InlineData("""{"Version":1,"Invites":{"11111111111111111111111111111111":{"Id":"11111111-1111-1111-1111-111111111111","Code":"valid1","RedeemedBy":[{"UserId":"00000000-0000-0000-0000-000000000000","Username":"a"}]}},"Users":{}}""")]
    [InlineData("""{"Version":1,"Invites":{},"Users":{"00000000000000000000000000000000":{"UserId":"00000000-0000-0000-0000-000000000000"}}}""")]
    [InlineData("""{"Version":1,"Invites":{},"Users":{"aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa":{"UserId":"bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb"}}}""")]
    [InlineData("""{"Version":1,"Invites":{"11111111111111111111111111111111":{"Id":"11111111-1111-1111-1111-111111111111","Code":"same1"},"22222222222222222222222222222222":{"Id":"22222222-2222-2222-2222-222222222222","Code":"SAME1"}},"Users":{}}""")]
    public void CorruptFileMovesToBadAndStartsEmpty(string content)
    {
        Directory.CreateDirectory(Path.GetDirectoryName(_folder.InvitesFile)!);
        File.WriteAllText(_folder.InvitesFile, content);
        var logger = new RecordingLogger<InviteStore>();

        var loaded = Store(logger).Load();

        Assert.Empty(loaded.Invites!);
        Assert.Empty(loaded.Users!);
        Assert.False(File.Exists(_folder.InvitesFile));
        Assert.Equal(content, File.ReadAllText(_folder.InvitesFile + ".bad"));
        Assert.Contains(logger.Entries, e => e.Level == LogLevel.Warning);
    }

    // --- InviteRegistry ---

    [Fact]
    public void CreateAndLookupEnforceCaseInsensitiveSlugUniquenessAndOrder()
    {
        var registry = Registry();

        Assert.Equal(InviteRegistryStatus.Ok, registry.CreateInvite(MakeInvite(InviteId1, "Alpha", createdAt: Now)));
        Assert.Equal(InviteRegistryStatus.CodeTaken, registry.CreateInvite(MakeInvite(InviteId2, "alpha", createdAt: Now.AddMinutes(1))));
        Assert.Equal(InviteRegistryStatus.Ok, registry.CreateInvite(MakeInvite(InviteId2, "Beta", createdAt: Now.AddMinutes(2))));

        var list = registry.GetInvites();
        Assert.Equal([InviteId2, InviteId1], list.Select(i => i.Id).ToArray());
        Assert.Equal(InviteId1, registry.GetInviteByCode("ALPHA")!.Id);

        // Mutating returned copy must not affect internal state.
        list[0].Code = "mutated";
        Assert.Equal("Beta", registry.GetInviteById(InviteId2)!.Code);
    }

    [Fact]
    public void UpdatePreservesUsesRedeemedByCreatedAtAndInFlightUses()
    {
        var registry = Registry();
        registry.CreateInvite(MakeInvite(InviteId1, "first", "Old", Now, maxUses: 3));
        registry.CreateInvite(MakeInvite(InviteId2, "taken", "Other", Now.AddMinutes(1)));

        Assert.True(registry.TryReserveRedemption("first", "alice", DefaultTemplateId, Now, out var res1, out _));
        Assert.True(registry.CommitRedemption(res1!, UserId1, "alice", "it", Now.AddSeconds(10)));
        Assert.True(registry.TryReserveRedemption("first", "bob", DefaultTemplateId, Now, out var res2, out _));

        Assert.Equal(
            InviteRegistryStatus.CodeTaken,
            registry.UpdateInvite(InviteId1, "TAKEN", "New", Now.AddDays(1), 5, 60, TemplateId, revoked: false));

        Assert.Equal(
            InviteRegistryStatus.Ok,
            registry.UpdateInvite(InviteId1, "renamed", "New", Now.AddDays(1), 5, 60, TemplateId, revoked: true));

        var updated = registry.GetInviteById(InviteId1)!;
        Assert.Equal("renamed", updated.Code);
        Assert.Equal("New", updated.Label);
        Assert.Equal(Now, updated.CreatedAt);
        Assert.Equal(1, updated.Uses);
        Assert.Equal("alice", Assert.Single(updated.RedeemedBy).Username);
        Assert.Equal(1, registry.GetInFlightUses(InviteId1));
        Assert.True(updated.Revoked);
        Assert.Null(registry.GetInviteByCode("first"));
        Assert.Equal(InviteId1, registry.GetInviteByCode("RENAMED")!.Id);

        registry.ReleaseReservation(res2!);
        Assert.Equal(0, registry.GetInFlightUses(InviteId1));
    }

    [Fact]
    public void ReservationValidatesStatusBeforeUsernamePendingAndBlocksExhaustedSingleUse()
    {
        var registry = Registry();
        registry.CreateInvite(MakeInvite(InviteId1, "single", maxUses: 1, userDurationMinutes: 60));

        Assert.True(registry.TryReserveRedemption("single", "alice", DefaultTemplateId, Now, out var res, out var failure));
        Assert.Null(failure);
        Assert.Equal(DefaultTemplateId, res!.EffectiveTemplateUserId);
        Assert.Equal(1, registry.GetInFlightUses(InviteId1));

        // Second reservation for same username hits Exhausted before UsernamePending.
        Assert.False(registry.TryReserveRedemption("single", "alice", DefaultTemplateId, Now, out _, out var secondFailure));
        Assert.Equal(InviteReserveFailure.Exhausted, secondFailure);

        // Multi-use invite hits UsernamePending for duplicate concurrent username.
        registry.CreateInvite(MakeInvite(InviteId2, "multi", maxUses: 5));
        Assert.True(registry.TryReserveRedemption("multi", "charlie", DefaultTemplateId, Now, out var multiRes, out _));
        Assert.False(registry.TryReserveRedemption("multi", "CHARLIE", DefaultTemplateId, Now, out _, out var pendingFailure));
        Assert.Equal(InviteReserveFailure.UsernamePending, pendingFailure);

        // Releasing twice must be safe and not disturb other reservations.
        Assert.True(registry.ReleaseReservation(res));
        Assert.False(registry.ReleaseReservation(res));
        Assert.Equal(0, registry.GetInFlightUses(InviteId1));

        // Revoked and Expired take precedence over UsernamePending too.
        Assert.Equal(
            InviteRegistryStatus.Ok,
            registry.UpdateInvite(InviteId1, "single", null, Now.AddMinutes(-1), 5, 60, null, revoked: true));
        Assert.False(registry.TryReserveRedemption("single", "CHARLIE", DefaultTemplateId, Now, out _, out var revokedFailure));
        Assert.Equal(InviteReserveFailure.Revoked, revokedFailure);

        Assert.Equal(
            InviteRegistryStatus.Ok,
            registry.UpdateInvite(InviteId1, "single", null, Now.AddMinutes(-1), 5, 60, null, revoked: false));
        Assert.False(registry.TryReserveRedemption("single", "CHARLIE", DefaultTemplateId, Now, out _, out var expiredFailure));
        Assert.Equal(InviteReserveFailure.Expired, expiredFailure);

        // Restore single-use active invite so it can be reserved again and committed.
        Assert.Equal(
            InviteRegistryStatus.Ok,
            registry.UpdateInvite(InviteId1, "single", null, null, 1, 60, null, revoked: false));
        Assert.True(registry.TryReserveRedemption("single", "bob", DefaultTemplateId, Now, out var bobRes, out _));
        Assert.True(registry.CommitRedemption(bobRes!, UserId2, "bob", "en", Now.AddSeconds(5)));
        Assert.False(registry.CommitRedemption(bobRes!, UserId2, "bob", "en", Now.AddSeconds(5)));
        Assert.False(registry.ReleaseReservation(bobRes!));

        var expiry = registry.GetUserExpiry(UserId2)!;
        Assert.Equal(Now.AddSeconds(5).AddMinutes(60), expiry.ExpiresAt);
        Assert.Equal("en", expiry.Language);
        Assert.Null(expiry.WarningSentAt);
        Assert.Null(expiry.AdminWarningSentAt);
        Assert.Null(expiry.DisabledAt);

        registry.ReleaseReservation(multiRes!);
    }

    [Fact]
    public void DeleteMidFlightStillCleansUpAndRecordsUserExpiry()
    {
        var registry = Registry();
        registry.CreateInvite(MakeInvite(InviteId1, "temp", "TempGroup", maxUses: 2, userDurationMinutes: 30, templateUserId: TemplateId));

        Assert.True(registry.TryReserveRedemption("temp", "alice", DefaultTemplateId, Now, out var res, out _));
        Assert.Equal(TemplateId, res!.EffectiveTemplateUserId);

        Assert.True(registry.DeleteInvite(InviteId1));
        Assert.Null(registry.GetInviteById(InviteId1));

        Assert.True(registry.CommitRedemption(res, UserId1, "alice", "it", Now.AddMinutes(1)));
        Assert.Equal(0, registry.GetInFlightUses(InviteId1));
        Assert.Null(registry.GetInviteById(InviteId1));

        var expiry = registry.GetUserExpiry(UserId1)!;
        Assert.Equal(Now.AddMinutes(31), expiry.ExpiresAt);
        Assert.Equal("TempGroup", expiry.InviteLabel);
        Assert.Equal("it", expiry.Language);

        // Reloading from disk keeps the expiry record and does not resurrect the deleted invite.
        var reloaded = Registry();
        Assert.Empty(reloaded.GetInvites());
        Assert.NotNull(reloaded.GetUserExpiry(UserId1));
    }

    [Fact]
    public void ConditionalMarksAndSetUserExpiryResetWarningFlagsAndPrunePreservesAuditTrail()
    {
        var registry = Registry();
        registry.CreateInvite(MakeInvite(InviteId1, "audit", maxUses: 2, userDurationMinutes: 60));
        Assert.True(registry.TryReserveRedemption("audit", "alice", null, Now, out var res, out _));
        Assert.True(registry.CommitRedemption(res!, UserId1, "alice", "it", Now));

        var originalExpiry = registry.GetUserExpiry(UserId1)!.ExpiresAt;

        Assert.False(registry.MarkWarningSent(UserId1, originalExpiry.AddMinutes(1), Now));
        Assert.False(registry.MarkAdminWarningSent(UserId1, originalExpiry.AddMinutes(1), Now));
        Assert.False(registry.MarkExpiredDisabled(UserId1, originalExpiry.AddMinutes(1), Now));

        Assert.True(registry.MarkWarningSent(UserId1, originalExpiry, Now.AddMinutes(10)));
        Assert.True(registry.MarkAdminWarningSent(UserId1, originalExpiry, Now.AddMinutes(11)));
        Assert.True(registry.MarkExpiredDisabled(UserId1, originalExpiry, Now.AddMinutes(60)));

        var marked = registry.GetUserExpiry(UserId1)!;
        Assert.Equal(Now.AddMinutes(10), marked.WarningSentAt);
        Assert.Equal(Now.AddMinutes(11), marked.AdminWarningSentAt);
        Assert.Equal(Now.AddMinutes(60), marked.DisabledAt);

        // Changing expiry with clearDisabledAt: false keeps DisabledAt while resetting both warning flags.
        var midExpiry = originalExpiry.AddDays(3);
        registry.SetUserExpiry(UserId1, midExpiry, clearDisabledAt: false);
        var keptDisabled = registry.GetUserExpiry(UserId1)!;
        Assert.Equal(midExpiry, keptDisabled.ExpiresAt);
        Assert.Equal(Now.AddMinutes(60), keptDisabled.DisabledAt);
        Assert.Null(keptDisabled.WarningSentAt);
        Assert.Null(keptDisabled.AdminWarningSentAt);
        Assert.Equal("Amici", keptDisabled.InviteLabel);
        Assert.Equal("it", keptDisabled.Language);

        // Extending expiry with clearDisabledAt: true resets both warning flags, preserves InviteLabel & Language, and clears DisabledAt.
        Assert.True(registry.MarkWarningSent(UserId1, midExpiry, Now.AddMinutes(20)));
        Assert.True(registry.MarkAdminWarningSent(UserId1, midExpiry, Now.AddMinutes(21)));
        var extended = originalExpiry.AddDays(7);
        registry.SetUserExpiry(UserId1, extended, clearDisabledAt: true);

        var updated = registry.GetUserExpiry(UserId1)!;
        Assert.Equal(extended, updated.ExpiresAt);
        Assert.Equal("Amici", updated.InviteLabel);
        Assert.Equal("it", updated.Language);
        Assert.Null(updated.WarningSentAt);
        Assert.Null(updated.AdminWarningSentAt);
        Assert.Null(updated.DisabledAt);

        // GetAllUserExpiries returns defensive copies.
        var all = registry.GetAllUserExpiries();
        all[UserId1].InviteLabel = "tampered";
        Assert.Equal("Amici", registry.GetUserExpiry(UserId1)!.InviteLabel);

        // Removing expiry and pruning deleted Jellyfin users never drops historical RedeemedBy.
        registry.SetUserExpiry(UserId2, extended, clearDisabledAt: false, inviteLabel: "Manual");
        Assert.Equal(1, registry.PruneUsers(id => id == UserId2));
        Assert.Null(registry.GetUserExpiry(UserId1));
        Assert.NotNull(registry.GetUserExpiry(UserId2));
        Assert.Equal("alice", Assert.Single(registry.GetInviteById(InviteId1)!.RedeemedBy).Username);

        Assert.True(registry.RemoveUserExpiry(UserId2));
        Assert.False(registry.RemoveUserExpiry(UserId2));
    }

    [Fact]
    public void PluginInviteSettingsDefaultsAreSafeWithoutPluginInstance()
    {
        IInviteSettings settings = new PluginInviteSettings();
        Assert.Equal(string.Empty, settings.PublicUrl);
        Assert.Null(settings.DefaultTemplateUserId);
        Assert.False(settings.HasInvalidDefaultTemplate);
        Assert.Equal(24, settings.ExpiryWarningHours);
        settings.Update("https://wonderflix.example/wonderflix/", TemplateId, 48);
    }
}
