using System.Collections.Immutable;
using System.Net;
using System.Text.Json;
using TubiDesk.Core;
using TubiDesk.Infrastructure;

namespace TubiDesk.Integration.Tests;

public sealed class SeriesResolverTests
{
    private static readonly Uri Origin = new("https://tubitv.com");

    [Fact]
    public async Task RestoredEpisodesJoinTheirSeriesAfterTwelveFailedLookups()
    {
        using var captures = LoadFixture("normal-successor");
        var observation = captures.RootElement.GetProperty("observations")[0].GetProperty("observation");
        var anchorRecord = observation.GetProperty("anchor");
        var anchor = Catalogue.ParseTitle(Url(String(anchorRecord, "canonical_path")))!;
        var successor = Catalogue.ParseTitle(Url(String(observation.GetProperty("successor"), "canonical_path")))!;
        var seriesId = String(anchorRecord, "series_id");
        var unavailable = Enumerable.Range(1, 12).Select(id => new PlaybackPosition(
            Url($"/en-gb/tv-shows/{id}/unavailable-episode"), $"Episode {id}", null, 20 + id, 1200, new(null, null, null)));
        var details = new EpisodeDetails(null, null, null, seriesId);
        var positions = unavailable.Concat([
            new PlaybackPosition(anchor.Url, anchor.DefaultName, null, 1200, 1200, details, EpisodeCompletion.Finished),
            new PlaybackPosition(successor.Url, successor.DefaultName, null, 77, 1200, details)
        ]).ToImmutableArray();
        var backup = LibraryBackup.Decode(LibraryBackup.Encode(LibrarySnapshot.Empty, positions));
        using var handler = new CatalogueHandler(observation);
        using var client = new HttpClient(handler);
        var lookup = new PublicTitleLookup(client);
        var cancellation = CancellationToken.None;
        var directory = Directory.CreateTempSubdirectory("tubi-series-");
        try
        {
            var file = Path.Combine(directory.FullName, "progress.json");
            var store = new PlaybackStore(file);
            await store.ApplyRestoreAsync(LibraryBackup.PreviewContinueWatching(store.Entries, backup), cancellation);
            Assert.All(store.Entries, entry => Assert.Null(entry.Episode!.SeriesId));
            Assert.DoesNotContain(store.Rows, row => row.Id == $"series/{seriesId}");

            var resolved = new List<int>();
            await foreach (int count in store.EnrichMissingSeriesIdsAsync(lookup.LoadEpisodeDetailsAsync, cancellation))
                resolved.Add(count);

            Assert.Equal([0, 0, 0, 0, 2], resolved);
            Assert.Equal(positions.Select(position => new Uri(position.Url).AbsolutePath), handler.Requested);
            var reopened = new PlaybackStore(file);
            await reopened.LoadAsync(cancellation);
            var row = Assert.Single(reopened.Rows, row => row.Id == $"series/{seriesId}");
            Assert.Equal([anchor.Id, successor.Id], row.Entries.Select(position => position.Page!.Id));
            Assert.Equal(anchor.Id, row.Anchor?.Page?.Id);
            Assert.Equal(77, Assert.Single(row.Checkpoints).Seconds);
            Assert.Equal(positions.ToArray(), reopened.Entries.ToArray());
        }
        finally { directory.Delete(recursive: true); }
    }

    [Theory]
    [InlineData("normal-successor")]
    [InlineData("season-rollover")]
    [InlineData("missing-successor")]
    public async Task ResolvesTheCapturedCatalogueWithoutChangingProgress(string fixture)
    {
        using var captures = LoadFixture(fixture);
        foreach (var capture in captures.RootElement.GetProperty("observations").EnumerateArray())
        {
            var observation = capture.GetProperty("observation");
            var series = String(observation, "seriesPath");
            var anchor = observation.GetProperty("anchor");
            var successor = observation.GetProperty("successor");
            var page = Catalogue.ParseTitle(Url(String(anchor, "canonical_path")))!;
            var target = successor.ValueKind == JsonValueKind.Object ? String(successor, "canonical_path") : null;
            using var handler = new CatalogueHandler(observation);
            using var client = new HttpClient(handler);
            var lookup = new PublicTitleLookup(client);
            var details = await lookup.LoadAsync(page, CancellationToken.None);
            Assert.Equal(String(anchor, "series_id"), details?.Episode?.SeriesId);

            var directory = Directory.CreateTempSubdirectory("tubi-series-");
            try
            {
                var file = Path.Combine(directory.FullName, "progress.json");
                var position = new PlaybackPosition(page.Url, page.DefaultName, null, 48, 1200, details!.Episode);
                var store = new PlaybackStore(file);
                await store.RecordAsync(position, true, CancellationToken.None);
                byte[] before = await File.ReadAllBytesAsync(file);

                handler.Requested.Clear();
                var result = await lookup.NextEpisodeAsync(page, Url(series), CancellationToken.None);
                Assert.Equal(target is null ? null : Url(target), result?.Url);
                if (target is not null)
                {
                    var source = String(observation.GetProperty("catalogueLinkEvidence")[0], "source_path");
                    string[] expected = source == series
                        ? [String(anchor, "canonical_path"), series, target]
                        : [String(anchor, "canonical_path"), series, source, target];
                    Assert.Equal(expected, handler.Requested);
                }
                else
                {
                    Assert.Equal([String(anchor, "canonical_path")], handler.Requested);

                    // The parent listing can be unavailable even while the anchor retains a usable page.
                    handler.Requested.Clear();
                    handler.AllowUnavailableAnchor = true;
                    Assert.Null(await lookup.NextEpisodeAsync(page, Url(series), CancellationToken.None));
                    Assert.Equal([String(anchor, "canonical_path"), series], handler.Requested);
                }
                Assert.Equal(before, await File.ReadAllBytesAsync(file));
                var reopened = new PlaybackStore(file);
                await reopened.LoadAsync(CancellationToken.None);
                Assert.Equal(position, reopened.Find(page.Id));
            }
            finally { directory.Delete(recursive: true); }
        }
    }

    [Theory]
    [InlineData("wrong-record")]
    [InlineData("wrong-series")]
    [InlineData("wrong-canonical")]
    [InlineData("unavailable-target")]
    [InlineData("missing-link")]
    [InlineData("foreign-link")]
    [InlineData("conflicting-links")]
    [InlineData("wrong-query")]
    [InlineData("duplicate-episode")]
    public async Task RejectsUnverifiedSuccessors(string fault)
    {
        using var captures = LoadFixture("normal-successor");
        var observation = captures.RootElement.GetProperty("observations")[0].GetProperty("observation");
        using var handler = new CatalogueHandler(observation, fault);
        using var client = new HttpClient(handler);
        var anchor = Catalogue.ParseTitle(Url(String(observation.GetProperty("anchor"), "canonical_path")))!;

        var result = await new PublicTitleLookup(client).NextEpisodeAsync(
            anchor, Url(String(observation, "seriesPath")), CancellationToken.None);

        Assert.Null(result);
        if (fault is "missing-link" or "foreign-link" or "conflicting-links" or "wrong-query" or "duplicate-episode")
            Assert.DoesNotContain(String(observation.GetProperty("successor"), "canonical_path"), handler.Requested);
        if (fault == "conflicting-links")
            Assert.Equal([String(observation.GetProperty("anchor"), "canonical_path"), String(observation, "seriesPath")],
                handler.Requested);
    }

    private static JsonDocument LoadFixture(string name) => JsonDocument.Parse(
        File.ReadAllBytes(Path.Combine(AppContext.BaseDirectory, "Fixtures", "Series", name + ".json")));

    private static string Url(string path) => new Uri(Origin, path).AbsoluteUri;
    private static string String(JsonElement node, string key) => node.GetProperty(key).GetString()!;
    private static bool Flag(JsonElement node, string key) =>
        node.TryGetProperty(key, out var value) && value.ValueKind == JsonValueKind.True;

    private sealed class CatalogueHandler(JsonElement observation, string? fault = null) : HttpMessageHandler
    {
        public List<string> Requested { get; } = [];
        public bool AllowUnavailableAnchor { get; set; }

        protected override Task<HttpResponseMessage> SendAsync(HttpRequestMessage request, CancellationToken cancellation)
        {
            var path = request.RequestUri!.AbsolutePath;
            Requested.Add(path);
            var anchor = observation.GetProperty("anchor");
            var successor = observation.GetProperty("successor");
            string series = String(observation, "seriesPath");
            var links = observation.TryGetProperty("catalogueLinkEvidence", out var evidence)
                ? evidence.EnumerateArray().ToArray() : [];
            string? html = null;
            if (path == String(anchor, "canonical_path"))
                html = EpisodeHtml(anchor, AllowUnavailableAnchor ? "available-anchor" : null);
            else if (successor.ValueKind == JsonValueKind.Object && path == String(successor, "canonical_path"))
                html = EpisodeHtml(successor, fault);
            else if (path == series || links.Any(link => String(link, "source_path") == path))
                html = SeriesHtml(path, links);

            return Task.FromResult(html is null ? new HttpResponseMessage(HttpStatusCode.NotFound)
                : new HttpResponseMessage(HttpStatusCode.OK) { Content = new StringContent(html) });
        }

        private static string EpisodeHtml(JsonElement episode, string? fault)
        {
            string path = String(episode, "canonical_path");
            string id = String(episode, "id");
            var record = new
            {
                id = fault == "wrong-record" ? "1" : id,
                type = String(episode, "type"),
                detailed_type = String(episode, "detailed_type"),
                series_id = fault == "wrong-series" ? "337" : String(episode, "series_id")
            };
            string data = JsonSerializer.Serialize(new { video = new { byId = new Dictionary<string, object> { [id] = record } } });
            string structured = JsonSerializer.Serialize(new Dictionary<string, string>
                { ["@type"] = "TVEpisode", ["url"] = Url(path), ["name"] = "Fixture episode" });
            var canonical = fault == "wrong-canonical" ? "/en-gb/tv-shows/1/other-episode" : path;
            return $"""
                <link rel="canonical" href="{canonical}">
                <script type="application/ld+json">{structured}</script>
                <script>window.__data = {data};</script>
                {Badge(fault == "unavailable-target" || (fault != "available-anchor" && Flag(episode, "content_unavailable")))}
                """;
        }

        private string SeriesHtml(string path, JsonElement[] links)
        {
            var key = observation.GetProperty("queryKeyPrefix").EnumerateArray().Select(item => item.GetString()).ToArray();
            if (fault == "wrong-query") key[1] = "337";
            var seasons = observation.TryGetProperty("seasons", out var listed)
                ? listed.EnumerateArray().ToArray() : [observation.GetProperty("season")];
            var order = seasons.Select(season =>
            {
                var episodes = season.GetProperty("episodeIDs").EnumerateArray().Select(item => item.GetString()).ToList();
                if (fault == "duplicate-episode") episodes.Add(episodes[0]);
                return new { number = String(season, "number"), episodes = episodes.Select(id => new { id }) };
            });
            string data = JsonSerializer.Serialize(new
            {
                queries = new[] { new { queryKey = key, state = new { data = new
                {
                    isSequential = Flag(observation, "sequential"), seasons = order
                } } } }
            });
            var paths = links.Where(link => String(link, "source_path") == path)
                .Select(link => String(link, "episode_path")).ToArray();
            paths = fault switch
            {
                "missing-link" => [],
                "foreign-link" => paths.Select(link => $"https://example.org{link}").ToArray(),
                "conflicting-links" => paths.SelectMany(link => new[] { link, link[..link.LastIndexOf('/')] + "/conflicting-link" }).ToArray(),
                _ => paths
            };
            return $"""
                <link rel="canonical" href="{path}">
                <script>window.__REACT_QUERY_STATE__ = {data};</script>
                {string.Concat(paths.Select(link => $"<a href=\"{link}\">Episode</a>"))}
                {Badge(Flag(observation, "seriesContentUnavailable"))}
                """;
        }

        private static string Badge(bool unavailable) =>
            unavailable ? """<div class="web-attributes__badges"><span>Content Unavailable</span></div>""" : "";
    }
}
