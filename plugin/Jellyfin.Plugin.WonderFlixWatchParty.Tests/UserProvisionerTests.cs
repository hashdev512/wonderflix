using Jellyfin.Data;
using Jellyfin.Database.Implementations.Entities;
using Jellyfin.Database.Implementations.Enums;
using Jellyfin.Plugin.WonderFlixWatchParty.Invites;
using Jellyfin.Plugin.WonderFlixWatchParty.Server;
using MediaBrowser.Controller.Library;
using MediaBrowser.Controller.Session;
using MediaBrowser.Model.Configuration;
using MediaBrowser.Model.Dto;
using MediaBrowser.Model.Users;
using Microsoft.Extensions.Logging;
using Microsoft.Extensions.Logging.Abstractions;
using Xunit;

namespace Jellyfin.Plugin.WonderFlixWatchParty.Tests;

public class UserProvisionerTests
{
    private static (JellyfinUserProvisioner Provisioner, InterfaceStub<IUserManager> Users, InterfaceStub<ISessionManager> Sessions, RecordingLogger<JellyfinUserProvisioner> Logger) CreateRig()
    {
        var (userManager, userStub) = InterfaceStub<IUserManager>.Create();
        var (sessionManager, sessionStub) = InterfaceStub<ISessionManager>.Create();
        var logger = new RecordingLogger<JellyfinUserProvisioner>();
        var provisioner = new JellyfinUserProvisioner(userManager, sessionManager, logger);
        return (provisioner, userStub, sessionStub, logger);
    }

    [Fact]
    public void UserExistsByNameTrimsAndGuardsEmptyValues()
    {
        var mario = new User("Mario", "provider", "reset");
        var (provisioner, userStub, _, _) = CreateRig();
        userStub.Handlers["GetUserByName"] = args =>
        {
            var name = (string?)args[0];
            if (string.IsNullOrWhiteSpace(name))
            {
                throw new ArgumentException("nome vuoto");
            }

            return string.Equals(name, "Mario", StringComparison.Ordinal) ? mario : null;
        };

        Assert.True(provisioner.UserExistsByName("Mario"));
        Assert.True(provisioner.UserExistsByName("  Mario  "));
        Assert.False(provisioner.UserExistsByName("Luigi"));
        Assert.False(provisioner.UserExistsByName(""));
        Assert.False(provisioner.UserExistsByName("   "));
        Assert.DoesNotContain(userStub.Calls, c => c.Name == "GetUserByName" && string.IsNullOrWhiteSpace((string?)c.Args[0]));
    }

    [Fact]
    public void TemplateExistsGuardsGuidEmpty()
    {
        var template = new User("Template", "provider", "reset");
        var (provisioner, userStub, _, _) = CreateRig();
        userStub.Handlers["GetUserById"] = args => (Guid)args[0]! == Guid.Empty
            ? throw new ArgumentException("userId vuoto")
            : (Guid)args[0]! == template.Id ? template : null;

        Assert.True(provisioner.TemplateExists(template.Id));
        Assert.False(provisioner.TemplateExists(Guid.NewGuid()));
        Assert.False(provisioner.TemplateExists(Guid.Empty));
        Assert.DoesNotContain(userStub.Calls, c => c.Name == "GetUserById" && (Guid)c.Args[0]! == Guid.Empty);
    }

    [Fact]
    public async Task MissingTemplateFailsBeforeCreatingAUser()
    {
        var template = new User("Template", "provider", "reset");
        var (provisioner, userStub, _, _) = CreateRig();
        userStub.Handlers["GetUserById"] = args => (Guid)args[0]! == Guid.Empty
            ? throw new ArgumentException("userId vuoto")
            : (Guid)args[0]! == template.Id ? template : null;
        userStub.Handlers["GetUserDto"] = _ => new UserDto { Policy = null };

        Assert.Equal(
            ProvisionResult.Fail(ProvisionFailure.TemplateMissing),
            await provisioner.CreateUserAsync("Luigi", "segreta", Guid.Empty, CancellationToken.None));
        Assert.Equal(
            ProvisionResult.Fail(ProvisionFailure.TemplateMissing),
            await provisioner.CreateUserAsync("Luigi", "segreta", Guid.NewGuid(), CancellationToken.None));
        Assert.Equal(
            ProvisionResult.Fail(ProvisionFailure.TemplateMissing),
            await provisioner.CreateUserAsync("Luigi", "segreta", template.Id, CancellationToken.None));

        Assert.DoesNotContain(userStub.Calls, c => c.Name == "CreateUserAsync");
        Assert.DoesNotContain(userStub.Calls, c => c.Name == "GetUserById" && (Guid)c.Args[0]! == Guid.Empty);
    }

    [Fact]
    public async Task CreatingWithATemplateCopiesPolicyBeforePasswordAndForcesSafeFlags()
    {
        var template = new User("Template", "provider", "reset");
        var created = new User("Luigi", "provider", "reset");
        var policy = new UserPolicy
        {
            IsAdministrator = true,
            IsDisabled = true,
            InvalidLoginAttemptCount = 4,
            EnableSubtitleManagement = true,
        };
        var config = new UserConfiguration { PlayDefaultAudioTrack = false };
        var (provisioner, userStub, _, _) = CreateRig();
        userStub.Handlers["GetUserById"] = args => (Guid)args[0]! == template.Id ? template : null;
        userStub.Handlers["GetUserDto"] = args => ReferenceEquals(args[0], template) && args[1] is null
            ? new UserDto { Policy = policy, Configuration = config }
            : null;
        userStub.Handlers["CreateUserAsync"] = args => (string)args[0]! == "Luigi"
            ? Task.FromResult(created)
            : Task.FromException<User>(new InvalidOperationException("nome imprevisto"));

        var result = await provisioner.CreateUserAsync("Luigi", "segreta", template.Id, CancellationToken.None);

        Assert.Equal(ProvisionResult.Ok(created.Id), result);

        var policyIndex = userStub.Calls.FindIndex(c => c.Name == "UpdatePolicyAsync");
        var configIndex = userStub.Calls.FindIndex(c => c.Name == "UpdateConfigurationAsync");
        var passwordIndex = userStub.Calls.FindIndex(c => c.Name == "ChangePassword");
        Assert.True(policyIndex >= 0);
        Assert.True(configIndex > policyIndex);
        Assert.True(passwordIndex > policyIndex);

        var appliedPolicy = Assert.IsType<UserPolicy>(userStub.Calls[policyIndex].Args[1]);
        Assert.Equal(created.Id, userStub.Calls[policyIndex].Args[0]);
        Assert.False(appliedPolicy.IsAdministrator);
        Assert.False(appliedPolicy.IsDisabled);
        Assert.Equal(0, appliedPolicy.InvalidLoginAttemptCount);
        Assert.True(appliedPolicy.EnableSubtitleManagement);

        Assert.Equal(created.Id, userStub.Calls[configIndex].Args[0]);
        Assert.Same(config, userStub.Calls[configIndex].Args[1]);

        Assert.Equal(new object?[] { created.Id, "segreta" }, userStub.Calls[passwordIndex].Args);
    }

    [Fact]
    public async Task CreatingWithATemplateWithoutConfigurationSkipsConfigurationUpdate()
    {
        var template = new User("Template", "provider", "reset");
        var created = new User("Luigi", "provider", "reset");
        var policy = new UserPolicy { IsAdministrator = true };
        var (provisioner, userStub, _, _) = CreateRig();
        userStub.Handlers["GetUserById"] = args => (Guid)args[0]! == template.Id ? template : null;
        userStub.Handlers["GetUserDto"] = _ => new UserDto { Policy = policy, Configuration = null };
        userStub.Handlers["CreateUserAsync"] = _ => Task.FromResult(created);

        var result = await provisioner.CreateUserAsync("Luigi", "segreta", template.Id, CancellationToken.None);

        Assert.Equal(ProvisionResult.Ok(created.Id), result);
        Assert.Contains(userStub.Calls, c => c.Name == "UpdatePolicyAsync");
        Assert.DoesNotContain(userStub.Calls, c => c.Name == "UpdateConfigurationAsync");
        Assert.Contains(userStub.Calls, c => c.Name == "ChangePassword");
    }

    [Fact]
    public async Task CreatingWithoutATemplateOnlyCreatesUserAndSetsPassword()
    {
        var created = new User("Luigi", "provider", "reset");
        var (provisioner, userStub, _, _) = CreateRig();
        userStub.Handlers["CreateUserAsync"] = _ => Task.FromResult(created);

        var result = await provisioner.CreateUserAsync("Luigi", "segreta", null, CancellationToken.None);

        Assert.Equal(ProvisionResult.Ok(created.Id), result);
        Assert.DoesNotContain(userStub.Calls, c => c.Name == "GetUserDto");
        Assert.DoesNotContain(userStub.Calls, c => c.Name == "UpdatePolicyAsync");
        Assert.DoesNotContain(userStub.Calls, c => c.Name == "UpdateConfigurationAsync");
        var change = Assert.Single(userStub.Calls, c => c.Name == "ChangePassword");
        Assert.Equal(new object?[] { created.Id, "segreta" }, change.Args);
    }

    [Fact]
    public async Task ArgumentExceptionDistinguishesTakenFromInvalidUsername()
    {
        var mario = new User("Mario", "provider", "reset");
        var (provisioner, userStub, _, _) = CreateRig();
        userStub.Handlers["CreateUserAsync"] = _ => Task.FromException<User>(new ArgumentException("non valido"));
        userStub.Handlers["GetUserByName"] = args =>
        {
            var name = (string?)args[0];
            if (string.IsNullOrWhiteSpace(name))
            {
                throw new ArgumentException("nome vuoto");
            }

            return string.Equals(name, "Mario", StringComparison.Ordinal) ? mario : null;
        };

        Assert.Equal(
            ProvisionResult.Fail(ProvisionFailure.UsernameTaken),
            await provisioner.CreateUserAsync("Mario", "segreta", null, CancellationToken.None));
        Assert.Equal(
            ProvisionResult.Fail(ProvisionFailure.InvalidUsername),
            await provisioner.CreateUserAsync("bad/name", "segreta", null, CancellationToken.None));
        Assert.Equal(
            ProvisionResult.Fail(ProvisionFailure.InvalidUsername),
            await provisioner.CreateUserAsync("   ", "segreta", null, CancellationToken.None));
        Assert.DoesNotContain(userStub.Calls, c => c.Name == "GetUserByName" && string.IsNullOrWhiteSpace((string?)c.Args[0]));
    }

    [Fact]
    public async Task FailedChangePasswordDeletesCreatedUserAndRethrows()
    {
        var created = new User("Luigi", "provider", "reset");
        var (provisioner, userStub, _, _) = CreateRig();
        userStub.Handlers["CreateUserAsync"] = _ => Task.FromResult(created);
        userStub.Handlers["ChangePassword"] = _ => Task.FromException(new InvalidOperationException("password"));

        var error = await Assert.ThrowsAsync<InvalidOperationException>(
            () => provisioner.CreateUserAsync("Luigi", "segreta", null, CancellationToken.None));

        Assert.Equal("password", error.Message);
        var delete = Assert.Single(userStub.Calls, c => c.Name == "DeleteUserAsync");
        Assert.Equal(created.Id, delete.Args[0]);
    }

    [Fact]
    public async Task FailedPolicyUpdateDeletesCreatedUserBeforeChangingPassword()
    {
        var template = new User("Template", "provider", "reset");
        var created = new User("Luigi", "provider", "reset");
        var (provisioner, userStub, _, _) = CreateRig();
        userStub.Handlers["GetUserById"] = args => (Guid)args[0]! == template.Id ? template : null;
        userStub.Handlers["GetUserDto"] = _ => new UserDto { Policy = new UserPolicy() };
        userStub.Handlers["CreateUserAsync"] = _ => Task.FromResult(created);
        userStub.Handlers["UpdatePolicyAsync"] = _ => Task.FromException(new InvalidOperationException("policy"));

        var error = await Assert.ThrowsAsync<InvalidOperationException>(
            () => provisioner.CreateUserAsync("Luigi", "segreta", template.Id, CancellationToken.None));

        Assert.Equal("policy", error.Message);
        Assert.DoesNotContain(userStub.Calls, c => c.Name == "ChangePassword");
        var delete = Assert.Single(userStub.Calls, c => c.Name == "DeleteUserAsync");
        Assert.Equal(created.Id, delete.Args[0]);
    }

    [Fact]
    public async Task FailedRollbackDeleteIsLoggedAndOriginalErrorStillThrows()
    {
        var created = new User("Luigi", "provider", "reset");
        var (provisioner, userStub, _, logger) = CreateRig();
        userStub.Handlers["CreateUserAsync"] = _ => Task.FromResult(created);
        userStub.Handlers["ChangePassword"] = _ => Task.FromException(new InvalidOperationException("originale"));
        userStub.Handlers["DeleteUserAsync"] = _ => Task.FromException(new IOException("pulizia"));

        var error = await Assert.ThrowsAsync<InvalidOperationException>(
            () => provisioner.CreateUserAsync("Luigi", "password-segreta", null, CancellationToken.None));

        Assert.Equal("originale", error.Message);
        var entry = Assert.Single(logger.Entries, e => e.Level == LogLevel.Error);
        Assert.IsType<IOException>(entry.Exception);
        Assert.Contains(created.Id.ToString("N"), entry.Message);
        Assert.DoesNotContain("password-segreta", entry.Message);
    }

    [Fact]
    public async Task SetUserEnabledReturnsFalseForEmptyOrUnknownUser()
    {
        var (userManager, userStub) = InterfaceStub<IUserManager>.Create();
        var (sessionManager, sessionStub) = InterfaceStub<ISessionManager>.Create();
        userStub.Handlers["GetUserById"] = args => (Guid)args[0]! == Guid.Empty
            ? throw new ArgumentException("userId vuoto")
            : null;
        var provisioner = new JellyfinUserProvisioner(
            userManager, sessionManager, NullLogger<JellyfinUserProvisioner>.Instance);

        Assert.False(await provisioner.SetUserEnabledAsync(Guid.Empty, false, CancellationToken.None));
        Assert.False(await provisioner.SetUserEnabledAsync(Guid.NewGuid(), true, CancellationToken.None));
        Assert.DoesNotContain(userStub.Calls, c => c.Name == "GetUserById" && (Guid)c.Args[0]! == Guid.Empty);
        Assert.DoesNotContain(userStub.Calls, c => c.Name == "UpdateUserAsync");
        Assert.Empty(sessionStub.Calls);
    }

    [Fact]
    public async Task DisablingUserUpdatesPermissionRevokesTokensAndSwallowsRevocationFailure()
    {
        var mario = new User("Mario", "provider", "reset") { InvalidLoginAttemptCount = 3 };
        var (provisioner, userStub, sessionStub, logger) = CreateRig();
        userStub.Handlers["GetUserById"] = args => (Guid)args[0]! == mario.Id ? mario : null;
        sessionStub.Handlers["RevokeUserTokens"] = _ => Task.FromException(new InvalidOperationException("sessioni"));

        Assert.True(await provisioner.SetUserEnabledAsync(mario.Id, false, CancellationToken.None));

        Assert.True(mario.HasPermission(PermissionKind.IsDisabled));
        Assert.Equal(3, mario.InvalidLoginAttemptCount);
        var update = Assert.Single(userStub.Calls, c => c.Name == "UpdateUserAsync");
        Assert.Same(mario, update.Args[0]);
        var revoke = Assert.Single(sessionStub.Calls, c => c.Name == "RevokeUserTokens");
        Assert.Equal(new object?[] { mario.Id, string.Empty }, revoke.Args);
        var entry = Assert.Single(logger.Entries, e => e.Level == LogLevel.Error);
        Assert.IsType<InvalidOperationException>(entry.Exception);
        Assert.Contains(mario.Id.ToString("N"), entry.Message);
    }

    [Fact]
    public async Task EnablingUserClearsDisabledAndLockoutWithoutRevokingTokens()
    {
        var mario = new User("Mario", "provider", "reset") { InvalidLoginAttemptCount = 5 };
        mario.SetPermission(PermissionKind.IsDisabled, true);
        var (provisioner, userStub, sessionStub, logger) = CreateRig();
        userStub.Handlers["GetUserById"] = args => (Guid)args[0]! == mario.Id ? mario : null;

        Assert.True(await provisioner.SetUserEnabledAsync(mario.Id, true, CancellationToken.None));

        Assert.False(mario.HasPermission(PermissionKind.IsDisabled));
        Assert.Equal(0, mario.InvalidLoginAttemptCount);
        var update = Assert.Single(userStub.Calls, c => c.Name == "UpdateUserAsync");
        Assert.Same(mario, update.Args[0]);
        Assert.Empty(sessionStub.Calls);
        Assert.Empty(logger.Entries);
    }
}
