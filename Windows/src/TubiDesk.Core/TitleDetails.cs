using System.Globalization;
using System.Text.Json;
using System.Text.RegularExpressions;
using System.Xml;

namespace TubiDesk.Core;

public sealed partial record EpisodeDetails(string? SeriesName, int? SeasonNumber, int? EpisodeNumber, string? SeriesId = null)
{
    public static EpisodeDetails Read(string? seriesName, int? season, int? episode, string? title, string? seriesId = null)
    {
        var match = NumberedTitle().Match(title ?? "");
        return new(
            string.IsNullOrWhiteSpace(seriesName) ? null : seriesName.Trim(),
            season is >= 0 and <= 999 ? season : Number(match.Groups[1].Value, 0, 999),
            episode is >= 1 and <= 9_999 ? episode : Number(match.Groups[2].Value, 1, 9_999),
            SeriesCatalogue.NormaliseSeriesId(seriesId));
    }

    public string DisplayName(string name)
    {
        string number = string.Join(":", new[] {
            SeasonNumber is int season ? FormattableString.Invariant($"S{season:D2}") : null,
            EpisodeNumber is int episode ? FormattableString.Invariant($"E{episode:D2}") : null
        }.OfType<string>());
        var match = NumberedTitle().Match(name);
        string title = SeasonNumber is not null && EpisodeNumber is not null && match.Success ? match.Groups[3].Value : name;
        return string.Join(" · ", new[] { SeriesName == title ? null : SeriesName,
            number.Length == 0 ? null : number, title }.OfType<string>());
    }

    private static int? Number(string value, int minimum, int maximum) =>
        int.TryParse(value, NumberStyles.None, CultureInfo.InvariantCulture, out int number)
            && number >= minimum && number <= maximum ? number : null;

    [GeneratedRegex(@"\AS([0-9]{1,3}):E([0-9]{1,4})\s*[-–—]\s*(\S.*)\z", RegexOptions.CultureInvariant)]
    private static partial Regex NumberedTitle();
}

public sealed partial record TitleDetails(string? Name, int? Year, int? Runtime, string? ImdbId,
    string? Trailer, bool? IsFeature, string? Artwork, EpisodeDetails? Episode = null, bool IsUnavailable = false)
{
    public TitleDetails FillMissing(TitleDetails? other) => other is null ? this : this with
    {
        Name = Name ?? other.Name, Year = Year ?? other.Year, Runtime = Runtime ?? other.Runtime,
        ImdbId = ImdbId ?? other.ImdbId, Trailer = Trailer ?? other.Trailer, Artwork = Artwork ?? other.Artwork,
        IsFeature = IsFeature ?? other.IsFeature, IsUnavailable = IsUnavailable || other.IsUnavailable,
        Episode = Episode is { } episode ? episode with { SeriesId = episode.SeriesId ?? other.Episode?.SeriesId } : other.Episode
    };

    public int? PlaybackDuration(TitleKind kind) => kind switch
    {
        TitleKind.Film when IsFeature == true => Runtime,
        TitleKind.Episode when Episode is not null => Runtime,
        _ => null
    };

    public static TitleDetails? Read(JsonElement root, TitlePage page)
    {
        if (Catalogue.ParseTitle(Text(root, "url"))?.Id != page.Id)
            return null;

        var entries = new List<JsonElement>();
        foreach (var script in Sequence(Value(root, "structuredData")))
        {
            if (script.ValueKind != JsonValueKind.String || script.GetString() is not { Length: <= 65_536 } json)
                continue;
            try
            {
                using var document = JsonDocument.Parse(json);
                var node = document.RootElement;
                var graph = Value(node, "@graph");
                if (graph.ValueKind == JsonValueKind.Array)
                    entries.AddRange(Sequence(graph).Select(e => e.Clone()));
                else if (node.ValueKind == JsonValueKind.Array)
                    entries.AddRange(Sequence(node).Select(e => e.Clone()));
                else
                    entries.Add(node.Clone());
            }
            catch (JsonException) { }
        }

        string type = page.Kind switch { TitleKind.Film => "Movie", TitleKind.Series => "TVSeries", _ => "TVEpisode" };
        var matches = entries.Where(e => Strings(Value(e, "@type")).Contains(type)
            && Catalogue.ParseTitle(Text(e, "url"))?.Id == page.Id).ToArray();
        var match = matches.FirstOrDefault();
        bool canonical = Catalogue.ParseTitle(Text(root, "canonical"))?.Id == page.Id;
        var catalogue = Value(root, "catalogue");
        var year = YearFrom(Text(Value(match, "releasedEvent"), "startDate"))
            ?? YearFrom(Text(match, "dateCreated")) ?? (canonical ? YearFrom(Text(root, "videoReleaseDate")) : null);
        var durations = matches.Select(e => RuntimeFrom(Text(e, "duration"))).OfType<int>().ToHashSet();
        bool conflicting = matches.Length == 0 && entries.Any(e => Strings(Value(e, "@type")).Contains("Movie"));
        if (canonical && !conflicting && int.TryParse(Text(root, "videoDuration"), NumberStyles.None,
            CultureInfo.InvariantCulture, out int runtime) && runtime is >= 1 and <= 86_400)
            durations.Add(runtime);

        var imdb = Strings(Value(match, "sameAs")).Select(ImdbFromUrl).OfType<string>().Distinct().ToArray();
        string? catalogueImdb = Text(catalogue, "imdbID");
        string? title = Text(match, "name")?.Trim();
        if (string.IsNullOrWhiteSpace(title) && (canonical || matches.Length > 0))
        {
            var documentTitle = Text(root, "documentTitle")?.Trim();
            if (documentTitle?.StartsWith("Watch ", StringComparison.Ordinal) == true)
            {
                foreach (string suffix in new[] { " Streaming Online | Tubi Free TV", " - Free Movies | Tubi", " - Free TV Shows | Tubi" })
                    if (documentTitle.EndsWith(suffix, StringComparison.Ordinal))
                        title = documentTitle[6..^suffix.Length].Trim();
            }
        }
        string? image = Strings(Value(match, "image")).FirstOrDefault(AllowedArtwork);
        bool? feature = canonical && !conflicting && page.Kind == TitleKind.Film
            ? Value(catalogue, "isFeatureFilm").ValueKind switch
            {
                JsonValueKind.True => true, JsonValueKind.False => false, _ => null
            }
            : null;
        // A series page or a stale episode document cannot authorise playback tracking.
        var episode = page.Kind == TitleKind.Episode && canonical && matches.Length > 0
            ? EpisodeDetails.Read(Text(Value(match, "partOfSeries"), "name") ?? Text(catalogue, "seriesName"),
                Integer(Value(match, "partOfSeason"), "seasonNumber"), Integer(match, "episodeNumber"), title,
                Text(catalogue, "seriesID"))
            : null;
        return new(string.IsNullOrWhiteSpace(title) ? null : title, year,
            (page.Kind == TitleKind.Film || episode is not null) && durations.Count == 1 ? durations.Single() : null,
            imdb.Length == 1 ? imdb[0] : LibraryBackup.IsImdbId(catalogueImdb) ? catalogueImdb : null,
            Strings(Value(catalogue, "trailerIDs")).Select(page.Trailer).FirstOrDefault(u => u is not null),
            feature, image, episode, Value(root, "unavailable").ValueKind == JsonValueKind.True);
    }

    public static bool AllowedArtwork(string address) => Uri.TryCreate(address, UriKind.Absolute, out var uri)
        && Catalogue.IsHttps(uri) && (uri.IdnHost == "images.tubitv.com" || uri.IdnHost == "canvas.tubitv.com");

    private static int? YearFrom(string? value) => value is { Length: >= 4 } && (value.Length == 4 || value[4] == '-')
        && int.TryParse(value.AsSpan(0, 4), NumberStyles.None, CultureInfo.InvariantCulture, out int year)
        && year is >= 1870 and <= 2100 ? year : null;

    private static int? RuntimeFrom(string? value)
    {
        if (value is null || !Duration().IsMatch(value))
            return null;
        try
        {
            double seconds = XmlConvert.ToTimeSpan(value).TotalSeconds;
            return seconds is >= 1 and <= 86_400 ? (int)seconds : null;
        }
        catch (FormatException) { return null; }
    }

    private static string? ImdbFromUrl(string value)
    {
        if (!Uri.TryCreate(value, UriKind.Absolute, out var uri) || !Catalogue.IsHttps(uri)
            || uri.IdnHost is not ("www.imdb.com" or "imdb.com"))
            return null;
        var path = uri.AbsolutePath.Split('/', StringSplitOptions.RemoveEmptyEntries);
        return path.Length == 2 && path[0] == "title" && LibraryBackup.IsImdbId(path[1]) ? path[1] : null;
    }

    private static JsonElement Value(JsonElement node, string name) =>
        node.ValueKind == JsonValueKind.Object && node.TryGetProperty(name, out var value) ? value : default;
    private static string? Text(JsonElement node, string name) =>
        Value(node, name) is { ValueKind: JsonValueKind.String } value ? value.GetString() : null;
    private static int? Integer(JsonElement node, string name) =>
        Value(node, name) is { ValueKind: JsonValueKind.Number } value && value.TryGetInt32(out int number)
            ? number : null;
    private static IEnumerable<JsonElement> Sequence(JsonElement value) =>
        value.ValueKind == JsonValueKind.Array ? value.EnumerateArray().Take(64) : [];
    private static IEnumerable<string> Strings(JsonElement value) => value.ValueKind == JsonValueKind.String
        ? [value.GetString()!] : Sequence(value).Where(e => e.ValueKind == JsonValueKind.String).Select(e => e.GetString()!);

    [GeneratedRegex(@"\APT(?:[0-9]{1,5}H)?(?:[0-9]{1,5}M)?(?:[0-9]{1,5}S)?\z", RegexOptions.CultureInvariant)]
    private static partial Regex Duration();
}
