using System.Text.Json;
using System.Text.RegularExpressions;
using AngleSharp.Dom;
using AngleSharp.Html.Parser;
using TubiDesk.Core;

namespace TubiDesk.Infrastructure;

public sealed partial class PublicTitleLookup(HttpClient client)
{
    public async Task<TitleDetails?> LoadAsync(TitlePage page, CancellationToken cancellation)
    {
        var result = await FetchAsync(page.Url, next => Catalogue.ParseTitle(next.AbsoluteUri)?.Id == page.Id, cancellation)
            .ConfigureAwait(false);
        if (result is not { } document) return null;
        using var stream = new MemoryStream(document.Bytes, writable: false);
        return await ParseAsync(stream, page, document.Address, cancellation).ConfigureAwait(false);
    }

    public async Task<EpisodeDetails?> LoadEpisodeDetailsAsync(TitlePage episode, CancellationToken cancellation)
    {
        try { return (await LoadAsync(episode, cancellation).ConfigureAwait(false))?.Episode; }
        catch (OperationCanceledException) when (!cancellation.IsCancellationRequested) { return null; }
        catch (Exception error) when (error is HttpRequestException or IOException or JsonException) { return null; }
    }

    /// Resolve an explicit episode action without opening a player or changing saved progress.
    public Task<TitlePage?> NextEpisodeAsync(PlaybackPosition position, CancellationToken cancellation) =>
        position.Page is { } episode && SeriesCatalogue.SeriesUrl(position.Episode?.SeriesId, episode) is { } seriesUrl
            ? NextEpisodeAsync(episode, seriesUrl, cancellation) : Task.FromResult<TitlePage?>(null);

    public async Task<TitlePage?> NextEpisodeAsync(TitlePage episode, string seriesUrl, CancellationToken cancellation,
        bool recoverMissingLinks = false)
    {
        if (episode.Kind != TitleKind.Episode || SeriesCatalogue.Listing.Parse(seriesUrl) is not { Season: null } listing)
            return null;
        try
        {
            var anchor = await LoadAsync(episode, cancellation).ConfigureAwait(false);
            if (anchor is null || anchor.IsUnavailable || anchor.Episode?.SeriesId != listing.SeriesId) return null;
            if (await ReadSeriesAsync(listing, cancellation).ConfigureAwait(false) is not
                SeriesCatalogue.ReadResult.Available(var catalogue) || catalogue.NextAfter(episode) is not { } successor)
                return null;
            return await VerifyEpisodeAsync(catalogue, successor.EpisodeId, cancellation, recoverMissingLinks).ConfigureAwait(false) is
                SeriesCatalogue.EpisodeResult.Verified(var page, _) ? page : null;
        }
        catch (OperationCanceledException) when (!cancellation.IsCancellationRequested) { return null; }
        catch (Exception error) when (error is HttpRequestException or IOException or JsonException) { return null; }
    }

    /// Load the ordered catalogue without fetching the details for every episode.
    public async Task<SeriesCatalogue.ReadResult> LoadSeriesProgressAsync(string seriesUrl, CancellationToken cancellation)
    {
        if (SeriesCatalogue.Listing.Parse(seriesUrl) is not { Season: null } listing)
            return new SeriesCatalogue.ReadResult.Unverified();
        try { return await ReadSeriesAsync(listing, cancellation).ConfigureAwait(false); }
        catch (OperationCanceledException) when (!cancellation.IsCancellationRequested) { return new SeriesCatalogue.ReadResult.Unverified(); }
        catch (Exception error) when (error is HttpRequestException or IOException or JsonException)
        {
            return new SeriesCatalogue.ReadResult.Unverified();
        }
    }

    /// Re-read the current series listing before offering the selected episode's link.
    public async Task<SeriesCatalogue.EpisodeResult> VerifySeriesEpisodeAsync(
        string seriesUrl, string episodeId, CancellationToken cancellation)
    {
        var result = await LoadSeriesProgressAsync(seriesUrl, cancellation).ConfigureAwait(false);
        if (result is SeriesCatalogue.ReadResult.Unavailable) return new SeriesCatalogue.EpisodeResult.Unavailable();
        if (result is not SeriesCatalogue.ReadResult.Available(var catalogue)) return new SeriesCatalogue.EpisodeResult.Unverified();
        return await VerifyListedEpisodeAsync(catalogue, episodeId, cancellation).ConfigureAwait(false);
    }

    public async Task<SeriesCatalogue.EpisodeResult> VerifyListedEpisodeAsync(
        SeriesCatalogue catalogue, string episodeId, CancellationToken cancellation)
    {
        try { return await VerifyEpisodeAsync(catalogue, episodeId, cancellation, recoverMissingLinks: true).ConfigureAwait(false); }
        catch (OperationCanceledException) when (!cancellation.IsCancellationRequested) { return new SeriesCatalogue.EpisodeResult.Unverified(); }
        catch (Exception error) when (error is HttpRequestException or IOException or JsonException)
        {
            return new SeriesCatalogue.EpisodeResult.Unverified();
        }
    }

    private async Task<SeriesCatalogue.EpisodeResult> VerifyEpisodeAsync(
        SeriesCatalogue catalogue, string episodeId, CancellationToken cancellation, bool recoverMissingLinks)
    {
        cancellation.ThrowIfCancellationRequested();
        if (catalogue.CanonicalListing.Season is not null || catalogue.SeasonOfEpisode(episodeId) is not { } seasonNumber)
            return new SeriesCatalogue.EpisodeResult.Unverified();
        var targets = catalogue.LinksTo(episodeId, catalogue);
        if (targets.Length == 0)
        {
            var season = catalogue.CanonicalListing with
            {
                Season = seasonNumber,
                Url = FormattableString.Invariant($"{catalogue.CanonicalListing.Url}/season-{seasonNumber}")
            };
            var result = await ReadSeriesAsync(season, cancellation).ConfigureAwait(false);
            cancellation.ThrowIfCancellationRequested();
            if (result is SeriesCatalogue.ReadResult.Unavailable) return new SeriesCatalogue.EpisodeResult.Unavailable();
            if (result is not SeriesCatalogue.ReadResult.Available(var seasonCatalogue) || !catalogue.HasSameOrder(seasonCatalogue))
                return new SeriesCatalogue.EpisodeResult.Unverified();
            targets = catalogue.LinksTo(episodeId, seasonCatalogue);
        }
        if (targets.Length > 1) return new SeriesCatalogue.EpisodeResult.Ambiguous();
        (TitlePage Page, TitleDetails Details)? resolved = null;
        if (targets is [var link])
        {
            if (await LoadAsync(link, cancellation).ConfigureAwait(false) is { } details)
                resolved = (link, details);
        }
        else if (recoverMissingLinks)
        {
            resolved = await RecoverEpisodeAsync(catalogue.CanonicalListing.EpisodeLookupUrl(episodeId), cancellation)
                .ConfigureAwait(false);
        }
        cancellation.ThrowIfCancellationRequested();
        if (resolved is not { } verified || verified.Details.Episode?.SeriesId != catalogue.CanonicalListing.SeriesId)
            return new SeriesCatalogue.EpisodeResult.Unverified();
        if (targets.Length == 0 && verified.Details.Episode.SeasonNumber is int reportedSeason && reportedSeason != seasonNumber)
            return new SeriesCatalogue.EpisodeResult.Unverified();
        return verified.Details.IsUnavailable ? new SeriesCatalogue.EpisodeResult.Unavailable()
            : new SeriesCatalogue.EpisodeResult.Verified(verified.Page, verified.Details);
    }

    private async Task<(TitlePage Page, TitleDetails Details)?> RecoverEpisodeAsync(string address, CancellationToken cancellation)
    {
        var expected = Catalogue.ParseTitle(address)!;
        var scope = new Uri(address).Segments[1];
        TitlePage? EpisodeAt(Uri url) => Catalogue.ParseTitle(url.AbsoluteUri) is { } page && page.Id == expected.Id
            && url.Segments[1] == scope ? page : null;

        var result = await FetchAsync(address, url => EpisodeAt(url) is not null, cancellation).ConfigureAwait(false);
        if (result is not { } response) return null;
        using var stream = new MemoryStream(response.Bytes, writable: false);
        using var document = await new HtmlParser().ParseDocumentAsync(stream, cancellation).ConfigureAwait(false);
        var candidates = document.QuerySelectorAll("link[rel='canonical']").Select(link =>
            link.GetAttribute("href") is { Length: > 0 } href && Uri.TryCreate(response.Address, href, out var url)
                ? EpisodeAt(url) : null).ToArray();
        if (candidates.FirstOrDefault() is not { } canonical || candidates.Any(candidate => candidate?.Url != canonical.Url))
            return null;
        var details = ParseDocument(document, canonical, response.Address);
        return details is null ? null : (canonical, details);
    }

    private async Task<SeriesCatalogue.ReadResult> ReadSeriesAsync(SeriesCatalogue.Listing listing, CancellationToken cancellation)
    {
        var result = await FetchAsync(listing.Url, next => listing.Matches(SeriesCatalogue.Listing.Parse(next.AbsoluteUri)), cancellation)
            .ConfigureAwait(false);
        if (result is not { } response) return new SeriesCatalogue.ReadResult.Unverified();
        using var stream = new MemoryStream(response.Bytes, writable: false);
        using var document = await new HtmlParser().ParseDocumentAsync(stream, cancellation).ConfigureAwait(false);
        var scripts = document.QuerySelectorAll("script:not([src])");
        var queries = ReadStates(scripts).Where(state => state.Key == "__REACT_QUERY_STATE__")
            .SelectMany(state => Items(Prop(state.Root, "queries")).Take(129)).Take(129).ToArray();
        if (queries.Length > 128) return new SeriesCatalogue.ReadResult.Unverified();
        var links = document.QuerySelectorAll("a[href]").Select(link => link.GetAttribute("href"))
            .Select(href => Uri.TryCreate(response.Address, href, out var url) ? url.AbsoluteUri : null)
            .OfType<string>().Where(url => url.Contains("/tv-shows/", StringComparison.Ordinal)).Take(4097).ToArray();
        if (links.Length > 4096) return new SeriesCatalogue.ReadResult.Unverified();
        var canonical = document.QuerySelector("link[rel='canonical']")?.GetAttribute("href");
        return SeriesCatalogue.Read(listing, response.Address.AbsoluteUri,
            !string.IsNullOrWhiteSpace(canonical) && Uri.TryCreate(response.Address, canonical, out var link)
                ? link.AbsoluteUri : null, queries, links, HasUnavailableBadge(document));
    }

    private async Task<(byte[] Bytes, Uri Address)?> FetchAsync(string address, Func<Uri, bool> allowsRedirect,
        CancellationToken cancellation)
    {
        using var timeout = CancellationTokenSource.CreateLinkedTokenSource(cancellation);
        timeout.CancelAfter(TimeSpan.FromSeconds(5));
        var target = new Uri(address);
        for (int attempt = 0; attempt < 3; attempt++)
        {
            using var response = await client.GetAsync(target, HttpCompletionOption.ResponseHeadersRead, timeout.Token)
                .ConfigureAwait(false);
            if ((int)response.StatusCode is >= 300 and < 400 && response.Headers.Location is { } location)
            {
                if (!Uri.TryCreate(target, location, out var next) || !allowsRedirect(next))
                    return null;
                target = next;
                continue;
            }
            if (!response.IsSuccessStatusCode)
                return null;
            var bytes = await HttpBodies.ReadAsync(response.Content, 8 * 1024 * 1024, timeout.Token).ConfigureAwait(false);
            return (bytes, target);
        }
        return null;
    }

    public static async Task<TitleDetails?> ParseAsync(Stream html, TitlePage page, Uri address, CancellationToken cancellation)
    {
        using var document = await new HtmlParser().ParseDocumentAsync(html, cancellation).ConfigureAwait(false);
        return ParseDocument(document, page, address);
    }

    private static TitleDetails? ParseDocument(IDocument document, TitlePage page, Uri address)
    {
        string? canonical = document.QuerySelector("link[rel='canonical']")?.GetAttribute("href");
        var scripts = document.QuerySelectorAll("script:not([src])");
        string id = page.Id.Split('/')[1];
        string type = page.Kind == TitleKind.Series ? "s" : "v";
        var records = new List<JsonElement>();
        foreach (var state in ReadStates(scripts))
        {
            if (state.Key == "__data")
            {
                var byId = Prop(Prop(state.Root, "video"), "byId");
                Add(Prop(byId, id));
                if (id.Length < 10) Add(Prop(byId, id.PadLeft(10, '0')));
            }
            else
                foreach (var query in Items(Prop(state.Root, "queries")).Take(128))
                    foreach (var entry in Items(Prop(Prop(Prop(query, "state"), "data"), "pages")).Take(16))
                        Add(entry);
        }

        var ids = records.Select(record => Text(record, "imdb_id")).OfType<string>().Where(LibraryBackup.IsImdbId).Distinct().ToArray();
        var trailers = records.Select(record => Items(Prop(record, "trailers"))
            .Select(item => Scalar(Prop(item, "id"))).OfType<string>().Where(value => page.Trailer(value) is not null)
            .ToHashSet(StringComparer.Ordinal)).Where(set => set.Count > 0).ToArray();
        var episodes = records.Where(record => Text(record, "detailed_type") == "episode").ToArray();
        var series = episodes.Select(record => Text(record, "series_title")).OfType<string>()
            .Where(name => !string.IsNullOrWhiteSpace(name)).Distinct().ToArray();
        var seriesIds = episodes.Select(record => SeriesCatalogue.NormaliseSeriesId(Scalar(Prop(record, "series_id"))))
            .OfType<string>().Distinct(StringComparer.Ordinal).ToArray();
        var types = records.Where(record => Text(record, "detailed_type") is not null).ToArray();
        var lookup = JsonSerializer.SerializeToElement(new
        {
            url = address.AbsoluteUri,
            canonical = !string.IsNullOrWhiteSpace(canonical) && Uri.TryCreate(address, canonical, out var link)
                ? link.AbsoluteUri : null,
            unavailable = HasUnavailableBadge(document),
            documentTitle = document.Title,
            videoReleaseDate = document.QuerySelector("meta[property='video:release_date']")?.GetAttribute("content"),
            videoDuration = document.QuerySelector("meta[property='video:duration']")?.GetAttribute("content"),
            structuredData = scripts.Where(script => script.GetAttribute("type") == "application/ld+json")
                .Select(script => script.TextContent).Where(value => value.Length <= 65_536).Take(32),
            catalogue = new
            {
                imdbID = ids.Length == 1 ? ids[0] : null,
                seriesName = series.Length == 1 ? series[0] : null,
                seriesID = seriesIds.Length == 1 && types.Length == episodes.Length ? seriesIds[0] : null,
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

    private static bool HasUnavailableBadge(IDocument document) =>
        document.QuerySelectorAll(".web-attributes__badges > *").Any(badge => Unavailable().IsMatch(badge.TextContent.Trim()));

    private static IEnumerable<(string Key, JsonElement Root)> ReadStates(IEnumerable<IElement> scripts)
    {
        foreach (var element in scripts.Take(128))
        {
            var assignment = Assignment().Match(element.TextContent.Trim());
            if (!assignment.Success) continue;
            JsonElement root;
            try
            {
                string json = Undefined().Replace(assignment.Groups[2].Value, match => match.Value == "undefined" ? "null" : match.Value);
                using var parsed = JsonDocument.Parse(json);
                root = parsed.RootElement.Clone();
            }
            catch (JsonException) { continue; }
            yield return (assignment.Groups[1].Value, root);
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

    [GeneratedRegex(@"\A(?:content\s+unavailable|contenu\s+indisponible|contenido\s+no\s+disponible)\z",
        RegexOptions.IgnoreCase | RegexOptions.CultureInvariant)]
    private static partial Regex Unavailable();

    [GeneratedRegex("""
        "(?:[^"\\]|\\[\s\S])*"|\bundefined\b
        """, RegexOptions.CultureInvariant | RegexOptions.NonBacktracking)]
    private static partial Regex Undefined();
}
