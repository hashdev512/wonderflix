using System.Text.RegularExpressions;
using Jellyfin.Plugin.WonderFlixWatchParty.Home;

namespace Jellyfin.Plugin.WonderFlixWatchParty.Downloads;

/// <summary>Le query per titolo da mandare a Prowlarr per una stagione, un episodio o un film (spec §3). Mai per ID.</summary>
public static class ReleaseQueries
{
    /// <summary>Al massimo così tante query Prowlarr per ricerca.</summary>
    public const int MaxQueries = 9;

    /// <summary>Stagione: il titolo con la stagione e da solo (<see cref="Main"/>), poi i titoli alternativi di quella stagione, poi quelli generali.</summary>
    public static IReadOnlyList<(string Type, string Query, int? Season, int? Episode)> ForSeason(SonarrSeries series, int season)
    {
        var all = Main(series.Title ?? string.Empty, season, null);
        var alts = Alternates(series);
        all.AddRange(alts.Where(a => a.SceneSeasonNumber == season).Select(Search));
        all.AddRange(alts.Where(a => a.SceneSeasonNumber == -1 || a.SeasonNumber == -1).Select(Search));
        return Finish(all);
    }

    /// <summary>
    /// Episodio: il titolo con stagione ed episodio e da solo (<see cref="Main"/>); per gli anime anche il titolo con il numero assoluto, e i titoli della stagione scene con il numero
    /// scene. Poi i titoli generali (per esempio quello italiano) con SxxEyy, e per gli anime con il numero assoluto.
    /// </summary>
    public static IReadOnlyList<(string Type, string Query, int? Season, int? Episode)> ForEpisode(SonarrSeries series, SonarrEpisode episode)
    {
        var title = series.Title ?? string.Empty;
        var all = Main(title, episode.SeasonNumber, episode.EpisodeNumber);
        var anime = series.SeriesType == "anime";
        var alts = Alternates(series);
        if (anime)
        {
            if (episode.AbsoluteEpisodeNumber is { } abs)
            {
                all.Add(("search", $"{title} {abs:00}", null, null));
            }

            if (episode.SceneSeasonNumber is { } sceneSeason && episode.SceneEpisodeNumber is { } sceneEpisode)
            {
                all.AddRange(alts
                    .Where(a => a.SceneSeasonNumber == sceneSeason)
                    .Select(a => ("search", $"{a.Title} {sceneEpisode:00}", (int?)null, (int?)null)));
            }
        }

        // Prima tutti con SxxEyy: col limite di query i titoli generali arrivano prima del numero assoluto.
        var general = alts.Where(a => a.SceneSeasonNumber == -1 || a.SeasonNumber == -1).ToList();
        all.AddRange(general.Select(a => ("search", $"{a.Title} S{episode.SeasonNumber:00}E{episode.EpisodeNumber:00}", (int?)null, (int?)null)));
        if (anime && episode.AbsoluteEpisodeNumber is { } absolute)
        {
            all.AddRange(general.Select(a => ("search", $"{a.Title} {absolute:00}", (int?)null, (int?)null)));
        }

        return Finish(all);
    }

    /// <summary>Film: titolo e anno, il titolo originale, poi i titoli alternativi in italiano e in inglese.</summary>
    public static IReadOnlyList<(string Type, string Query, int? Season, int? Episode)> ForMovie(RadarrMovie movie)
    {
        var all = new List<(string Type, string Query, int? Season, int? Episode)>
        {
            ("movie", $"{movie.Title} {movie.Year}", null, null),
            ("movie", movie.OriginalTitle ?? string.Empty, null, null),
        };
        var alts = (movie.AlternateTitles ?? []).OfType<RadarrAlternateTitle>().ToList();
        foreach (var language in new[] { "Italian", "English" })
        {
            all.AddRange(alts.Where(a => a.Language?.Name == language).Select(a => ("movie", a.Title ?? string.Empty, (int?)null, (int?)null)));
        }

        return Finish(all);
    }

    // Servono tutte e due: col solo titolo gli indexer danno al massimo 100 release di tutte le stagioni, con i numeri
    // ("Titolo S02E01") si perdono i pack e i nomi scritti in altro modo ("Season 2").
    private static List<(string Type, string Query, int? Season, int? Episode)> Main(string title, int season, int? episode) =>
        [("tvsearch", title, season, episode), ("tvsearch", title, null, null)];

    private static List<SonarrAlternateTitle> Alternates(SonarrSeries series) => (series.AlternateTitles ?? []).OfType<SonarrAlternateTitle>().ToList();

    private static (string Type, string Query, int? Season, int? Episode) Search(SonarrAlternateTitle alt) => ("search", alt.Title ?? string.Empty, null, null);

    // Toglie le query vuote e i doppioni (senza maiuscole e spazi doppi), tiene l'ordine e tronca a MaxQueries.
    private static List<(string Type, string Query, int? Season, int? Episode)> Finish(List<(string Type, string Query, int? Season, int? Episode)> all)
    {
        var seen = new HashSet<(string, string, int?, int?)>();
        var result = new List<(string Type, string Query, int? Season, int? Episode)>();
        foreach (var (type, query, season, episode) in all)
        {
            var clean = Regex.Replace(query, @"\s+", " ").Trim();
            if (clean.Length > 0 && seen.Add((type, clean.ToLowerInvariant(), season, episode)))
            {
                result.Add((type, clean, season, episode));
            }
        }

        return result.Take(MaxQueries).ToList();
    }
}
