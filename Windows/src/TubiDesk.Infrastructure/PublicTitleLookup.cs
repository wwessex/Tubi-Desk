using System.Text.Json;
using System.Text.RegularExpressions;
using AngleSharp.Html.Parser;
using TubiDesk.Core;

namespace TubiDesk.Infrastructure;

public sealed partial class PublicTitleLookup(HttpClient client)
{
    public async Task<TitleDetails?> LoadAsync(TitlePage page, CancellationToken cancellation)
    {
        using var timeout = CancellationTokenSource.CreateLinkedTokenSource(cancellation);
        timeout.CancelAfter(TimeSpan.FromSeconds(5));
        var target = new Uri(page.Url);
        for (int attempt = 0; attempt < 3; attempt++)
        {
            using var response = await client.GetAsync(target, HttpCompletionOption.ResponseHeadersRead, timeout.Token)
                .ConfigureAwait(false);
            if ((int)response.StatusCode is >= 300 and < 400 && response.Headers.Location is { } location)
            {
                if (!Uri.TryCreate(target, location, out var next) || Catalogue.ParseTitle(next.AbsoluteUri)?.Id != page.Id)
                    return null;
                target = next;
                continue;
            }
            if (!response.IsSuccessStatusCode)
                return null;
            var bytes = await HttpBodies.ReadAsync(response.Content, 8 * 1024 * 1024, timeout.Token).ConfigureAwait(false);
            using var stream = new MemoryStream(bytes, writable: false);
            return await ParseAsync(stream, page, target, timeout.Token).ConfigureAwait(false);
        }
        return null;
    }

    public static async Task<TitleDetails?> ParseAsync(Stream html, TitlePage page, Uri address, CancellationToken cancellation)
    {
        using var document = await new HtmlParser().ParseDocumentAsync(html, cancellation).ConfigureAwait(false);
        string? canonical = document.QuerySelector("link[rel='canonical']")?.GetAttribute("href");
        var scripts = document.QuerySelectorAll("script:not([src])");
        string id = page.Id.Split('/')[1];
        string type = page.Kind == TitleKind.Series ? "s" : "v";
        var records = new List<JsonElement>();
        foreach (var element in scripts.Take(128))
        {
            string text = element.TextContent;
            var assignment = Assignment().Match(text.Trim());
            if (!assignment.Success)
                continue;
            try
            {
                string json = Undefined().Replace(assignment.Groups[2].Value, match => match.Value == "undefined" ? "null" : match.Value);
                using var parsed = JsonDocument.Parse(json);
                if (assignment.Groups[1].Value == "__data")
                {
                    var byId = Prop(Prop(parsed.RootElement, "video"), "byId");
                    Add(Prop(byId, id));
                    if (id.Length < 10) Add(Prop(byId, id.PadLeft(10, '0')));
                }
                else
                {
                    foreach (var query in Items(Prop(parsed.RootElement, "queries")).Take(128))
                        foreach (var entry in Items(Prop(Prop(Prop(query, "state"), "data"), "pages")).Take(16))
                            Add(entry);
                }
            }
            catch (JsonException) { }
        }

        var ids = records.Select(record => Text(record, "imdb_id")).OfType<string>().Where(LibraryBackup.IsImdbId).Distinct().ToArray();
        var trailers = records.Select(record => Items(Prop(record, "trailers"))
            .Select(item => Scalar(Prop(item, "id"))).OfType<string>().Where(value => page.Trailer(value) is not null)
            .ToHashSet(StringComparer.Ordinal)).Where(set => set.Count > 0).ToArray();
        var types = records.Where(record => Text(record, "detailed_type") is not null).ToArray();
        var lookup = JsonSerializer.SerializeToElement(new
        {
            url = address.AbsoluteUri,
            canonical = Uri.TryCreate(address, canonical, out var link) ? link?.AbsoluteUri : null,
            documentTitle = document.Title,
            videoReleaseDate = document.QuerySelector("meta[property='video:release_date']")?.GetAttribute("content"),
            videoDuration = document.QuerySelector("meta[property='video:duration']")?.GetAttribute("content"),
            structuredData = scripts.Where(script => script.GetAttribute("type") == "application/ld+json")
                .Select(script => script.TextContent).Where(value => value.Length <= 65_536).Take(32),
            catalogue = new
            {
                imdbID = ids.Length == 1 ? ids[0] : null,
                trailerIDs = trailers.Length == 0 ? [] : trailers[0].Where(id => trailers.All(set => set.Contains(id))).ToArray(),
                isFeatureFilm = types.Length == 0 ? (bool?)null : types.All(record => Text(record, "detailed_type") == "movie"
                    && Prop(record, "parent_id").ValueKind is JsonValueKind.Null or JsonValueKind.Undefined)
            }
        });
        return TitleDetails.Read(lookup, page);

        void Add(JsonElement record)
        {
            if (Text(record, "type") == type && Scalar(Prop(record, "id")) == id)
                records.Add(record.Clone());
        }
    }

    private static JsonElement Prop(JsonElement value, string name) =>
        value.ValueKind == JsonValueKind.Object && value.TryGetProperty(name, out var field) ? field : default;
    private static string? Text(JsonElement value, string name) =>
        Prop(value, name) is { ValueKind: JsonValueKind.String } field ? field.GetString() : null;
    private static string? Scalar(JsonElement value) => value.ValueKind switch
    {
        JsonValueKind.Number => value.GetRawText(), JsonValueKind.String => value.GetString(), _ => null
    };
    private static IEnumerable<JsonElement> Items(JsonElement value) =>
        value.ValueKind == JsonValueKind.Array ? value.EnumerateArray() : [];

    [GeneratedRegex(@"\Awindow\.(__data|__REACT_QUERY_STATE__)\s*=\s*(\{[\s\S]*\})\s*;?\z", RegexOptions.CultureInvariant | RegexOptions.NonBacktracking)]
    private static partial Regex Assignment();

    [GeneratedRegex("""
        "(?:[^"\\]|\\[\s\S])*"|\bundefined\b
        """, RegexOptions.CultureInvariant | RegexOptions.NonBacktracking)]
    private static partial Regex Undefined();
}
