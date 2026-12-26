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
    [InlineData(null)]
    [InlineData(EpisodeCompletion.Finished)]
    [InlineData(EpisodeCompletion.Dismissed)]
    public async Task SeriesProgressMatchesRestoredCheckpointsOnlyAfterVerification(EpisodeCompletion? completion)
    {
        using var fixture = LoadFixture("season-rollover");
        var observation = fixture.RootElement.GetProperty("observations")[0].GetProperty("observation");
        using var handler = new CatalogueHandler(observation);
        using var client = new HttpClient(handler);
        var lookup = new PublicTitleLookup(client);
        var token = CancellationToken.None;
        string listing = Url(String(observation, "seriesPath"));
        var projection = Assert.IsType<SeriesCatalogue.ReadResult.Available>(await lookup.LoadSeriesProgressAsync(listing, token));
        var result = await lookup.VerifyListedEpisodeAsync(projection.Catalogue,
            String(observation.GetProperty("successor"), "id"), token);
        var verified = Assert.IsType<SeriesCatalogue.EpisodeResult.Verified>(result);
        var episode = Assert.IsType<SeriesEpisodeIdentity>(SeriesEpisodeIdentity.From(verified));

        var directory = Directory.CreateTempSubdirectory("tubi-series-");
        try
        {
            string file = Path.Combine(directory.FullName, "progress.json");
            var store = new PlaybackStore(file);
            var library = new LibraryStore(Path.Combine(directory.FullName, "library.json"));
            await library.LoadAsync(token);
            int seconds = completion is null ? 165 : 1200;
            var checkpoint = new PlaybackPosition(verified.Page.Url, verified.Page.DefaultName, null, seconds, 1200,
                verified.Details.Episode, completion);
            var backup = LibraryBackup.Decode(LibraryBackup.Encode(LibrarySnapshot.Empty, [checkpoint]));
            await store.ApplyRestoreAsync(LibraryBackup.PreviewContinueWatching(store.Entries, backup), token);

            Assert.Null(SeriesEpisodeIdentity.From(new SeriesCatalogue.EpisodeResult.Ambiguous()));
            Assert.Null(SeriesEpisodeIdentity.From(new SeriesCatalogue.EpisodeResult.Unverified()));
            var candidate = Assert.Single(projection.Catalogue.CheckpointCandidates(store.Entries));
            Assert.Null(candidate.Episode!.SeriesId);
            var restored = Assert.IsType<PlaybackPosition>(store.FindEpisodeEntry(episode));
            Assert.Equal(candidate, restored);
            Assert.Equal(seconds, restored.Seconds);
            Assert.Equal(completion, restored.Completion);
            await library.RegisterVerifiedEpisodeWatchAsync(episode, restored, token);
            Assert.Equal(completion is null ? (bool?)null : true, library.EpisodeWatched(episode));
            var reopened = new PlaybackStore(file);
            await reopened.LoadAsync(token);
            Assert.Equal(restored, Assert.Single(reopened.Entries));

            var conflicting = restored with { Episode = restored.Episode! with { SeriesId = "337" } };
            string conflictFile = Path.Combine(directory.FullName, "conflicting.json");
            await File.WriteAllBytesAsync(conflictFile, JsonSerializer.SerializeToUtf8Bytes(new[] { conflicting }), token);
            var conflictingStore = new PlaybackStore(conflictFile);
            await conflictingStore.LoadAsync(token);
            Assert.Equal(conflicting, Assert.Single(conflictingStore.Entries));
            Assert.Empty(projection.Catalogue.CheckpointCandidates(conflictingStore.Entries));
            Assert.Null(conflictingStore.FindEpisodeEntry(episode));
            var untouchedLibrary = new LibraryStore(Path.Combine(directory.FullName, "untouched.json"));
            await untouchedLibrary.LoadAsync(token);
            await untouchedLibrary.RegisterVerifiedEpisodeWatchAsync(episode, conflicting, token);
            Assert.Null(untouchedLibrary.EpisodeWatched(episode));
        }
        finally { directory.Delete(recursive: true); }
    }

    [Theory]
    [InlineData("normal-successor")]
    [InlineData("season-rollover")]
    [InlineData("missing-successor")]
    public async Task ResolvesTheCapturedCatalogueWithoutChangingProgress(string fixture)
    {
        var cancellation = TestContext.Current.CancellationToken;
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
            var details = await lookup.LoadAsync(page, cancellation);
            Assert.Equal(String(anchor, "series_id"), details?.Episode?.SeriesId);

            var directory = Directory.CreateTempSubdirectory("tubi-series-");
            try
            {
                var file = Path.Combine(directory.FullName, "progress.json");
                var position = new PlaybackPosition(page.Url, page.DefaultName, null, 48, 1200, details!.Episode);
                var store = new PlaybackStore(file);
                await store.RecordAsync(position, true, cancellation);
                byte[] before = await File.ReadAllBytesAsync(file, cancellation);

                handler.Requested.Clear();
                var result = await lookup.NextEpisodeAsync(page, Url(series), cancellation);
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
                    Assert.Null(await lookup.NextEpisodeAsync(page, Url(series), cancellation));
                    Assert.Equal([String(anchor, "canonical_path"), series], handler.Requested);
                }
                Assert.Equal(before, await File.ReadAllBytesAsync(file, cancellation));
                var reopened = new PlaybackStore(file);
                await reopened.LoadAsync(cancellation);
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

    [Fact]
    public async Task ProjectsTheSharedSeriesProgressCases()
    {
        using var cases = LoadFixture("series-progress-cases");
        foreach (var scenario in cases.RootElement.EnumerateArray())
        {
            using var captures = LoadFixture(String(scenario, "capture"));
            foreach (var capture in captures.RootElement.GetProperty("observations").EnumerateArray())
            {
                var observation = capture.GetProperty("observation");
                var seriesPath = String(observation, "seriesPath");
                var fault = scenario.TryGetProperty("fault", out var value) ? value.GetString() : null;
                var links = scenario.TryGetProperty("additionalLinks", out var extra) ? extra.EnumerateArray().ToArray() : [];
                using var handler = new CatalogueHandler(observation, fault, links, Flag(scenario, "idsOnly"));
                using var client = new HttpClient(handler);
                var lookup = new PublicTitleLookup(client);
                var projection = await lookup.LoadSeriesProgressAsync(Url(seriesPath), CancellationToken.None);

                if (projection is SeriesCatalogue.ReadResult.Available(var catalogue))
                {
                    Assert.Equal("available", String(scenario, "listingStatus"));
                    Assert.Equal(String(observation.GetProperty("anchor"), "series_id"), catalogue.CanonicalListing.SeriesId);
                    var seasons = observation.TryGetProperty("seasons", out var listed)
                        ? listed.EnumerateArray().ToArray() : [observation.GetProperty("season")];
                    Assert.Equal(seasons.Length, catalogue.Seasons.Length);
                    foreach (var (season, projected) in seasons.Zip(catalogue.Seasons))
                    {
                        Assert.Equal(String(season, "number"), projected.Number.ToString(System.Globalization.CultureInfo.InvariantCulture));
                        Assert.Equal(season.GetProperty("episodeIDs").EnumerateArray().Select(id => id.GetString()),
                            projected.EpisodeIds);
                    }
                }
                else
                {
                    Assert.Equal(String(scenario, "listingStatus"),
                        projection is SeriesCatalogue.ReadResult.Unavailable ? "unavailable" : "unverified");
                }
                Assert.Equal([seriesPath], handler.Requested);
                handler.Requested.Clear();

                var result = await lookup.VerifySeriesEpisodeAsync(Url(seriesPath), String(scenario, "episodeID"), CancellationToken.None);
                var status = result switch
                {
                    SeriesCatalogue.EpisodeResult.Verified => "verified",
                    SeriesCatalogue.EpisodeResult.Ambiguous => "ambiguous",
                    SeriesCatalogue.EpisodeResult.Unavailable => "unavailable",
                    _ => "unverified"
                };
                Assert.Equal(String(scenario, "episodeStatus"), status);
                if (result is SeriesCatalogue.EpisodeResult.Verified(var page, var details))
                {
                    Assert.Equal(Url(String(scenario, "targetPath")), page.Url);
                    var label = observation.GetProperty("successor").GetProperty("label");
                    Assert.Equal(label.GetProperty("season").GetInt32(), details.Episode?.SeasonNumber);
                    Assert.Equal(label.GetProperty("episode").GetInt32(), details.Episode?.EpisodeNumber);
                }
                Assert.Equal(scenario.GetProperty("requestedPaths").EnumerateArray().Select(path => path.GetString()),
                    handler.Requested);
            }
        }
    }

    [Fact]
    public async Task CancelsAnEpisodeRecoveryWhileTheIdRedirectIsInFlight()
    {
        using var fixture = LoadFixture("season-rollover");
        var observation = fixture.RootElement.GetProperty("observations")[0].GetProperty("observation");
        using var cancellation = new CancellationTokenSource();
        using var handler = new CatalogueHandler(observation, idsOnly: true)
        {
            OnRequest = path =>
            {
                if (path == "/en-gb/tv-shows/200028778") cancellation.Cancel();
            }
        };
        using var client = new HttpClient(handler);
        var lookup = new PublicTitleLookup(client);

        await Assert.ThrowsAnyAsync<OperationCanceledException>(() => lookup.VerifySeriesEpisodeAsync(
            Url(String(observation, "seriesPath")), "200028778", cancellation.Token));
        Assert.Contains("/en-gb/tv-shows/200028778", handler.Requested);
    }

    private static JsonDocument LoadFixture(string name) => JsonDocument.Parse(
        File.ReadAllBytes(Path.Combine(AppContext.BaseDirectory, "Fixtures", "Series", name + ".json")));

    private static string Url(string path) => new Uri(Origin, path).AbsoluteUri;
    private static string String(JsonElement node, string key) => node.GetProperty(key).GetString()!;
    private static bool Flag(JsonElement node, string key) =>
        node.TryGetProperty(key, out var value) && value.ValueKind == JsonValueKind.True;

    private sealed class CatalogueHandler(JsonElement observation, string? fault = null, JsonElement[]? extraLinks = null,
        bool idsOnly = false) : HttpMessageHandler
    {
        public List<string> Requested { get; } = [];
        public bool AllowUnavailableAnchor { get; set; }
        public Action<string>? OnRequest { get; init; }

        protected override Task<HttpResponseMessage> SendAsync(HttpRequestMessage request, CancellationToken cancellation)
        {
            var path = request.RequestUri!.AbsolutePath;
            Requested.Add(path);
            OnRequest?.Invoke(path);
            var anchor = observation.GetProperty("anchor");
            var successor = observation.GetProperty("successor");
            string series = String(observation, "seriesPath");
            var links = observation.TryGetProperty("catalogueLinkEvidence", out var evidence)
                ? evidence.EnumerateArray().ToArray() : [];
            var seasonPaths = links.Select(link => String(link, "source_path")).ToHashSet(StringComparer.Ordinal);
            if (idsOnly) links = [];
            if (extraLinks is not null) links = [.. links, .. extraLinks];
            string? html = null;
            if (idsOnly && successor.ValueKind == JsonValueKind.Object &&
                path == $"/en-gb/tv-shows/{String(successor, "id")}")
            {
                string target = String(successor, "canonical_path");
                if (fault == "wrong-redirect-scope") target = target.Replace("/en-gb/", "/en-au/", StringComparison.Ordinal);
                var redirect = new HttpResponseMessage(HttpStatusCode.MovedPermanently);
                redirect.Headers.Location = new Uri(target, UriKind.Relative);
                return Task.FromResult(redirect);
            }
            if (path == String(anchor, "canonical_path"))
                html = EpisodeHtml(anchor, AllowUnavailableAnchor ? "available-anchor" : null);
            else if (successor.ValueKind == JsonValueKind.Object && path == String(successor, "canonical_path"))
                html = EpisodeHtml(successor, fault);
            else if (path == series || seasonPaths.Contains(path) || links.Any(link => String(link, "source_path") == path))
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
            var label = episode.GetProperty("label");
            string structured = JsonSerializer.Serialize(new Dictionary<string, object>
            {
                ["@type"] = "TVEpisode",
                ["url"] = Url(path),
                ["name"] = "Fixture episode",
                ["episodeNumber"] = label.GetProperty("episode").GetInt32(),
                ["partOfSeason"] = new { seasonNumber = fault == "wrong-episode-season" ? 1 : label.GetProperty("season").GetInt32() }
            });
            var canonical = fault == "wrong-canonical" ? "/en-gb/tv-shows/1/other-episode" : path;
            var conflict = fault == "conflicting-canonicals" ? $"<link rel=\"canonical\" href=\"/en-gb/tv-shows/{id}/other-slug\">" : "";
            return $"""
                <link rel="canonical" href="{canonical}">
                {conflict}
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
                var number = String(season, "number");
                var episodes = season.GetProperty("episodeIDs").EnumerateArray().Select(item => item.GetString()).ToList();
                if (fault == "duplicate-episode") episodes.Add(episodes[0]);
                if (fault == "mismatched-season-order" && path.EndsWith($"/season-{number}", StringComparison.Ordinal))
                    episodes.Reverse();
                return new { number, episodes = episodes.Select(id => new { id }) };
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
            string canonical = fault == "wrong-series-canonical" ? "/en-gb/series/999999/other-series" : path;
            return $"""
                <link rel="canonical" href="{canonical}">
                <script>window.__REACT_QUERY_STATE__ = {data};</script>
                {string.Concat(paths.Select(link => $"<a href=\"{link}\">Episode</a>"))}
                {Badge(Flag(observation, "seriesContentUnavailable") || (fault == "unavailable-season" && path != String(observation, "seriesPath")))}
                """;
        }

        private static string Badge(bool unavailable) =>
            unavailable ? """<div class="web-attributes__badges"><span>Content Unavailable</span></div>""" : "";
    }
}
