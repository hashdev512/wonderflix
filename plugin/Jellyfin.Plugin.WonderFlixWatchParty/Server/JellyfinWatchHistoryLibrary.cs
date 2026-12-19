using Jellyfin.Data.Enums;
using Jellyfin.Database.Implementations.Entities;
using Jellyfin.Plugin.WonderFlixWatchParty.Hub;
using MediaBrowser.Controller.Drawing;
using MediaBrowser.Controller.Entities;
using MediaBrowser.Controller.Entities.Movies;
using MediaBrowser.Controller.Entities.TV;
using MediaBrowser.Controller.Library;
using MediaBrowser.Model.Entities;

namespace Jellyfin.Plugin.WonderFlixWatchParty.Server;

/// <summary>
/// Legge i titoli visti e i metadati della cronologia dalla libreria di
/// Jellyfin, usando le stesse chiamate compatibili con 10.11.0/10.11.9 di
/// <see cref="JellyfinCollectionDirectory"/> e <see cref="JellyfinLibraryAccess"/>.
/// </summary>
public sealed class JellyfinWatchHistoryLibrary(
    ILibraryManager libraryManager,
    IUserManager userManager,
    IUserDataManager userDataManager,
    IImageProcessor imageProcessor) : IWatchHistoryLibrary
{
    public IReadOnlyList<PlayedLibraryItem> GetPlayedItems(Guid userId)
    {
        var user = userId == Guid.Empty ? null : userManager.GetUserById(userId);
        if (user is null)
        {
            return [];
        }

        var items = libraryManager.GetItemList(new InternalItemsQuery(user)
        {
            IncludeItemTypes = [BaseItemKind.Movie, BaseItemKind.Episode],
            IsVirtualItem = false,
            IsPlayed = true,
        });
        var seriesCache = new Dictionary<Guid, Series?>();
        var result = new List<PlayedLibraryItem>();
        foreach (var item in items)
        {
            if (item is Movie or Episode)
            {
                result.Add(BuildItem(user, item, seriesCache));
            }
        }

        return result;
    }

    public IReadOnlyDictionary<Guid, PlayedLibraryItem> GetVisibleItems(Guid userId, IEnumerable<Guid> itemIds)
    {
        var user = userId == Guid.Empty ? null : userManager.GetUserById(userId);
        var result = new Dictionary<Guid, PlayedLibraryItem>();
        if (user is null)
        {
            return result;
        }

        var seriesCache = new Dictionary<Guid, Series?>();
        foreach (var itemId in itemIds.Distinct())
        {
            if (itemId == Guid.Empty)
            {
                continue;
            }

            var item = libraryManager.GetItemById(itemId);
            if (item is Movie or Episode && !item.IsVirtualItem && item.IsVisibleStandalone(user))
            {
                result[itemId] = BuildItem(user, item, seriesCache);
            }
        }

        return result;
    }

    private PlayedLibraryItem BuildItem(User user, BaseItem item, Dictionary<Guid, Series?> seriesCache)
    {
        var userData = userDataManager.GetUserData(user, item);
        // Jellyfin salva le date in UTC, a volte senza dirlo (Kind Unspecified).
        DateTimeOffset? lastPlayed = userData?.LastPlayedDate is { } date
            ? new DateTimeOffset(DateTime.SpecifyKind(date, DateTimeKind.Utc))
            : null;
        var playCount = userData?.PlayCount ?? 0;
        var primaryTag = ImageTag(item, ImageType.Primary);
        var backdropTag = ImageTag(item, ImageType.Backdrop);
        Guid? backdropItemId = backdropTag is not null ? item.Id : null;
        long? runtimeTicks = item.RunTimeTicks is > 0 ? item.RunTimeTicks : null;

        if (item is Episode episode)
        {
            Guid? seriesId = episode.SeriesId == Guid.Empty ? null : episode.SeriesId;
            Guid? seasonId = episode.SeasonId == Guid.Empty ? null : episode.SeasonId;
            Series? series = null;
            if (seriesId is { } sid && !seriesCache.TryGetValue(sid, out series))
            {
                series = libraryManager.GetItemById(sid) as Series;
                seriesCache[sid] = series;
            }

            var seriesPrimaryTag = series is null ? null : ImageTag(series, ImageType.Primary);
            if (backdropTag is null && series is not null)
            {
                var seriesBackdrop = ImageTag(series, ImageType.Backdrop);
                if (seriesBackdrop is not null)
                {
                    backdropItemId = series.Id;
                    backdropTag = seriesBackdrop;
                }
            }

            return new PlayedLibraryItem(
                episode.Id,
                "Episode",
                episode.Name ?? string.Empty,
                seriesId,
                episode.SeriesName ?? series?.Name,
                seasonId,
                episode.ParentIndexNumber,
                episode.IndexNumber,
                episode.ProductionYear,
                runtimeTicks,
                lastPlayed,
                playCount,
                primaryTag,
                seriesPrimaryTag,
                backdropItemId,
                backdropTag);
        }

        return new PlayedLibraryItem(
            item.Id,
            "Movie",
            item.Name ?? string.Empty,
            null,
            null,
            null,
            null,
            null,
            item.ProductionYear,
            runtimeTicks,
            lastPlayed,
            playCount,
            primaryTag,
            null,
            backdropItemId,
            backdropTag);
    }

    private string? ImageTag(BaseItem item, ImageType type)
    {
        var image = item.GetImageInfo(type, 0);
        return image is null ? null : imageProcessor.GetImageCacheTag(item, image);
    }
}
