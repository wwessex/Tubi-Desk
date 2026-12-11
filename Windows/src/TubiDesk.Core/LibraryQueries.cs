using System.Globalization;

namespace TubiDesk.Core;

public sealed record WatchlistResult(IReadOnlyList<SavedTitle> Titles, bool HasUnknownRuntime, bool HasUnknownImdb);
public sealed record DoubleFeature(SavedTitle First, SavedTitle Second)
{
    public int TotalSeconds => First.RuntimeSeconds!.Value + Second.RuntimeSeconds!.Value;
}

public enum QuickGroup { Title, Collection, SavedView }
public sealed record QuickResult(QuickGroup Group, string Id, string Name, int? Year = null)
{
    public string Label => TitleNames.WithYear(Name, Year);
}

public static class LibraryQueries
{
    public static WatchlistResult Watchlist(LibrarySnapshot library, WatchlistOptions options, string search,
        IReadOnlyDictionary<string, Scores> scores, bool favourites = false)
    {
        var members = options.CollectionId is Guid id
            ? library.Collections.FirstOrDefault(c => c.Id == id)?.TitleIds.ToHashSet(StringComparer.Ordinal)
            : null;
        var filtered = library.Titles.Where(title =>
            (!favourites || title.IsFavourite)
            && (!options.UnwatchedOnly || !title.IsWatched)
            && (options.Kind is null || title.Kind == options.Kind)
            && (options.ReleaseDecade is null || title.ReleaseYear / 10 * 10 == options.ReleaseDecade)
            && (members is null || members.Contains(title.Id))
            && Contains(title.DisplayName, search.Trim())).ToArray();

        bool missingRuntime = false;
        if (options.MaximumRuntimeMinutes is int minutes)
        {
            missingRuntime = filtered.Any(title => title.Kind == TitleKind.Film && title.RuntimeMinutes is null);
            filtered = filtered.Where(title => title.Kind == TitleKind.Film && title.RuntimeMinutes <= minutes).ToArray();
        }

        bool missingImdb = false;
        if (options.MinimumImdbScore is int score)
        {
            missingImdb = filtered.Any(title => scores.GetValueOrDefault(title.Id).Imdb is null);
            filtered = filtered.Where(title => scores.GetValueOrDefault(title.Id).Imdb >= score).ToArray();
        }

        double SortKey(SavedTitle title) => options.Sort switch
        {
            WatchlistSort.ReleaseYear => title.ReleaseYear ?? double.NegativeInfinity,
            WatchlistSort.ShortestFirst => -title.RuntimeSeconds ?? double.NegativeInfinity,
            WatchlistSort.ImdbScore => scores.GetValueOrDefault(title.Id).Imdb ?? double.NegativeInfinity,
            WatchlistSort.TmdbScore => scores.GetValueOrDefault(title.Id).Tmdb ?? double.NegativeInfinity,
            _ => 0
        };

        var ordered = filtered.OrderByDescending(SortKey).ThenByDescending(t => t.DateAdded)
            .ThenBy(t => t.Id, StringComparer.Ordinal).ToArray();
        return new(ordered, missingRuntime, missingImdb);
    }

    public static IReadOnlyList<QuickResult> QuickOpen(LibrarySnapshot library, string query)
    {
        var terms = query.Split((char[]?)null, StringSplitOptions.RemoveEmptyEntries);
        return library.Titles.OrderBy(t => t.BaseName, StringComparer.CurrentCultureIgnoreCase)
            .ThenBy(t => t.ReleaseYear ?? int.MaxValue).ThenBy(t => t.Id, StringComparer.Ordinal)
            .Select(t => new QuickResult(QuickGroup.Title, t.Id, t.BaseName, t.ReleaseYear))
            .Concat(library.Collections.OrderBy(c => c.Name, StringComparer.CurrentCultureIgnoreCase)
                .Select(c => new QuickResult(QuickGroup.Collection, c.Id.ToString(), c.Name)))
            .Concat(library.SavedViews.OrderBy(v => v.Name, StringComparer.CurrentCultureIgnoreCase)
                .Select(v => new QuickResult(QuickGroup.SavedView, v.Id.ToString(), v.Name)))
            .Where(entry => terms.All(term => Contains(entry.Label, term))).ToArray();
    }

    public static SavedTitle? Pick(IReadOnlyList<SavedTitle> results, string? excluded)
    {
        var candidates = results.Count > 1 ? results.Where(title => title.Id != excluded).ToArray() : results;
        return candidates.Count == 0 ? null : candidates[Random.Shared.Next(candidates.Count)];
    }

    public static DoubleFeature? PickPair(IEnumerable<SavedTitle> results, int minutes)
    {
        if (minutes is < 1 or > 1440)
            return null;
        int budget = minutes * 60;
        var eligible = results.Where(title => !title.IsWatched && title.Kind == TitleKind.Film
            && title.RuntimeSeconds is > 0 && title.RuntimeSeconds < budget).OrderBy(t => t.RuntimeSeconds).ToArray();
        if (eligible.Length < 2)
            return null;

        var starts = eligible.Where((title, index) =>
            title.RuntimeSeconds + eligible[index == 0 ? 1 : 0].RuntimeSeconds <= budget).ToArray();
        if (starts.Length == 0)
            return null;
        var first = starts[Random.Shared.Next(starts.Length)];
        var partners = eligible.Where(title => title.Id != first.Id && title.RuntimeSeconds + first.RuntimeSeconds <= budget).ToArray();
        return new(first, partners[Random.Shared.Next(partners.Length)]);
    }

    public static bool Contains(string text, string query) =>
        CultureInfo.CurrentCulture.CompareInfo.IndexOf(text, query,
            CompareOptions.IgnoreCase | CompareOptions.IgnoreNonSpace | CompareOptions.IgnoreWidth) >= 0;
}
