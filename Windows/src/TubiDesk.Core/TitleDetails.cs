using System.Globalization;
using System.Text.Json;
using System.Text.RegularExpressions;
using System.Xml;

namespace TubiDesk.Core;

public sealed partial record TitleDetails(string? Name, int? Year, int? Runtime, string? ImdbId,
    string? Trailer, bool? IsFeature, string? Artwork)
{
    public TitleDetails FillMissing(TitleDetails? other) => other is null ? this : this with
    {
        Name = Name ?? other.Name, Year = Year ?? other.Year, Runtime = Runtime ?? other.Runtime,
        ImdbId = ImdbId ?? other.ImdbId, Trailer = Trailer ?? other.Trailer, Artwork = Artwork ?? other.Artwork,
        IsFeature = IsFeature ?? other.IsFeature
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
        return new(string.IsNullOrWhiteSpace(title) ? null : title, year,
            page.Kind == TitleKind.Film && durations.Count == 1 ? durations.Single() : null,
            imdb.Length == 1 ? imdb[0] : LibraryBackup.IsImdbId(catalogueImdb) ? catalogueImdb : null,
            Strings(Value(catalogue, "trailerIDs")).Select(page.Trailer).FirstOrDefault(u => u is not null),
            feature, image);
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
    private static IEnumerable<JsonElement> Sequence(JsonElement value) =>
        value.ValueKind == JsonValueKind.Array ? value.EnumerateArray().Take(64) : [];
    private static IEnumerable<string> Strings(JsonElement value) => value.ValueKind == JsonValueKind.String
        ? [value.GetString()!] : Sequence(value).Where(e => e.ValueKind == JsonValueKind.String).Select(e => e.GetString()!);

    [GeneratedRegex(@"\APT(?:[0-9]{1,5}H)?(?:[0-9]{1,5}M)?(?:[0-9]{1,5}S)?\z", RegexOptions.CultureInvariant)]
    private static partial Regex Duration();
}
