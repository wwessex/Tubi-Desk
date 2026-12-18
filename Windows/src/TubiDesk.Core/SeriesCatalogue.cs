using System.Collections.Immutable;
using System.Text.Json;
using System.Text.RegularExpressions;

namespace TubiDesk.Core;

public sealed partial class SeriesCatalogue
{
    public sealed record Listing(string SeriesId, int? Season, string Url)
    {
        public static Listing? Parse(string? value)
        {
            if (!Uri.TryCreate(value, UriKind.Absolute, out var uri) || !Catalogue.IsTubi(uri))
                return null;

            var address = value!.Split('?', '#')[0].TrimEnd('/');
            var match = SeasonRoute().Match(address);
            var page = Catalogue.ParseTitle(match.Success ? match.Groups[1].Value : address);
            if (page?.Kind != TitleKind.Series || NormaliseSeriesId(page.Id.Split('/')[1]) is not { } id)
                return null;

            int? season = match.Success ? int.Parse(match.Groups[2].Value, System.Globalization.CultureInfo.InvariantCulture) : null;
            return new(id, season, season is int number ? FormattableString.Invariant($"{page.Url}/season-{number}") : page.Url);
        }

        public bool Matches(Listing? other) => other is not null && SeriesId == other.SeriesId &&
            Season == other.Season && Scope(Url) == Scope(other.Url);

        public string EpisodeLookupUrl(string episodeId)
        {
            var scope = Scope(Url);
            return Catalogue.Home + (Catalogue.IsLocale(scope) ? scope + "/" : "") + "tv-shows/" + episodeId;
        }

        private static string Scope(string url) => new Uri(url).AbsolutePath.Split('/')[1];
    }

    public sealed record Successor(string EpisodeId, int Season);
    public sealed record Season(int Number, ImmutableArray<string> EpisodeIds);
    public ImmutableArray<Season> Seasons { get; }
    private readonly TitlePage[] links;
    public Listing CanonicalListing { get; }

    public abstract record ReadResult
    {
        public sealed record Available(SeriesCatalogue Catalogue) : ReadResult;
        public sealed record Unavailable : ReadResult;
        public sealed record Unverified : ReadResult;
    }

    public abstract record EpisodeResult
    {
        public sealed record Verified(TitlePage Page, TitleDetails Details) : EpisodeResult;
        public sealed record Ambiguous : EpisodeResult;
        public sealed record Unavailable : EpisodeResult;
        public sealed record Unverified : EpisodeResult;
    }

    private SeriesCatalogue(ImmutableArray<Season> seasons, TitlePage[] links, Listing canonical)
    {
        Seasons = seasons;
        this.links = links;
        CanonicalListing = canonical;
    }

    public static string? NormaliseSeriesId(string? value)
    {
        if (value is not { Length: > 0 and <= 20 } || !value.All(char.IsAsciiDigit))
            return null;
        var id = value.TrimStart('0');
        return id.Length > 0 ? id : null;
    }

    public static string? SeriesUrl(string? parent, TitlePage episode)
    {
        if (episode.Kind != TitleKind.Episode || NormaliseSeriesId(parent) is not { } id)
            return null;
        var scope = new Uri(episode.Url).Segments[1].TrimEnd('/');
        return Catalogue.Home + (Catalogue.IsLocale(scope) ? scope + "/" : "") + "series/" + id;
    }

    public static ReadResult Read(Listing listing, string? documentUrl, string? canonicalUrl,
        IEnumerable<JsonElement> queries, IEnumerable<string> links, bool unavailable)
    {
        if (!listing.Matches(Listing.Parse(documentUrl)) ||
            Listing.Parse(canonicalUrl) is not { } canonical || !listing.Matches(canonical))
            return new ReadResult.Unverified();
        if (unavailable)
            return new ReadResult.Unavailable();

        var states = queries.Where(query =>
        {
            var key = Value(query, "queryKey");
            return key.ValueKind == JsonValueKind.Array && key.GetArrayLength() >= 2 &&
                Scalar(key[0]) == "seriesPaginationInfo" && NormaliseSeriesId(Scalar(key[1])) == listing.SeriesId;
        }).Select(query => ReadSeasons(Value(Value(query, "state"), "data"))).ToArray();
        var order = states.FirstOrDefault();
        if (order is not { } seasons || states.Any(other => other is not { } value || !SameOrder(seasons, value)))
            return new ReadResult.Unverified();

        return new ReadResult.Available(new SeriesCatalogue(seasons, links.Select(Catalogue.ParseTitle).OfType<TitlePage>()
            .Where(page => page.Kind == TitleKind.Episode).ToArray(), canonical));
    }

    public Successor? NextAfter(TitlePage episode)
    {
        if (episode.Kind != TitleKind.Episode)
            return null;
        var id = episode.Id.Split('/')[1];
        for (int season = 0; season < Seasons.Length; season++)
        {
            var current = Seasons[season];
            int offset = current.EpisodeIds.IndexOf(id);
            if (offset < 0)
                continue;
            if (offset + 1 < current.EpisodeIds.Length)
                return new(current.EpisodeIds[offset + 1], current.Number);
            if (season + 1 < Seasons.Length && Seasons[season + 1] is { } next &&
                next.Number == current.Number + 1 && next.EpisodeIds.Length > 0)
                return new(next.EpisodeIds[0], next.Number);
            return null;
        }
        return null;
    }

    public int? SeasonOfEpisode(string episodeId) =>
        Seasons.FirstOrDefault(season => season.EpisodeIds.Contains(episodeId))?.Number;

    /// <summary>Prioritise saved episodes for verification while preserving stored recency.</summary>
    public IEnumerable<PlaybackPosition> CheckpointCandidates(IEnumerable<PlaybackPosition> entries)
    {
        var listed = Seasons.SelectMany(season => season.EpisodeIds).Select(id => $"tv-shows/{id}")
            .ToHashSet(StringComparer.Ordinal);
        return entries.Where(entry => entry.Page is { } page && listed.Contains(page.Id) &&
            (entry.Episode?.SeriesId is null || NormaliseSeriesId(entry.Episode.SeriesId) == CanonicalListing.SeriesId));
    }

    public TitlePage[] LinksTo(string episodeId, SeriesCatalogue listing) =>
        HasSameOrder(listing)
        ? listing.links.Where(link => link.Id == $"tv-shows/{episodeId}").DistinctBy(link => link.Url).ToArray()
        : [];

    public bool HasSameOrder(SeriesCatalogue other) =>
        ReferenceEquals(this, other) || SameOrder(Seasons, other.Seasons);

    private static ImmutableArray<Season>? ReadSeasons(JsonElement data)
    {
        var raw = Value(data, "seasons");
        if (Value(data, "isSequential").ValueKind != JsonValueKind.True || raw.ValueKind != JsonValueKind.Array ||
            raw.GetArrayLength() is 0 or > 256)
            return null;
        var seen = new HashSet<string>(StringComparer.Ordinal);
        var result = new List<Season>();
        int previous = -1;
        foreach (var season in raw.EnumerateArray())
        {
            var numberText = Scalar(Value(season, "number"));
            var episodes = Value(season, "episodes");
            if (numberText is not { Length: > 0 and <= 3 } || !numberText.All(char.IsAsciiDigit) ||
                !int.TryParse(numberText, out var number) || number <= previous ||
                episodes.ValueKind != JsonValueKind.Array || episodes.GetArrayLength() > 4096)
                return null;

            var ids = new List<string>();
            foreach (var episode in episodes.EnumerateArray())
            {
                var id = Scalar(Value(episode, "id"));
                if (NormaliseSeriesId(id) is null || id![0] == '0' || !seen.Add(id))
                    return null;
                ids.Add(id);
            }
            result.Add(new(number, ids.ToImmutableArray()));
            previous = number;
        }
        return result.ToImmutableArray();
    }

    private static bool SameOrder(ImmutableArray<Season> first, ImmutableArray<Season> second) =>
        first.Length == second.Length && first.Zip(second).All(pair =>
            pair.First.Number == pair.Second.Number && pair.First.EpisodeIds.SequenceEqual(pair.Second.EpisodeIds));

    private static JsonElement Value(JsonElement node, string key) =>
        node.ValueKind == JsonValueKind.Object && node.TryGetProperty(key, out var value) ? value : default;

    private static string? Scalar(JsonElement value) => value.ValueKind switch
    {
        JsonValueKind.String => value.GetString(), JsonValueKind.Number => value.GetRawText(), _ => null
    };

    [GeneratedRegex(@"\A(.+/series/[0-9]+/[^/]+)/season-([0-9]{1,3})\z", RegexOptions.CultureInvariant)]
    private static partial Regex SeasonRoute();
}
