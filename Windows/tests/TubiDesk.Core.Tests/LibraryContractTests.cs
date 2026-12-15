using System.Text;
using System.Text.Json;
using TubiDesk.Core;

namespace TubiDesk.Core.Tests;

public sealed class LibraryContractTests
{
    private static BackupDocument Fixture(string name) => LibraryBackup.Decode(File.ReadAllBytes(
        Path.Combine(AppContext.BaseDirectory, "Fixtures", name + ".json")));

    [Theory]
    [InlineData("macos-v1", 1)]
    [InlineData("macos-v2", 2)]
    [InlineData("macos-v3", 3)]
    public void SwiftExportsDecodeWithStableIdentifiersAndSwiftEpoch(string file, int version)
    {
        var backup = Fixture(file);
        Assert.Equal(version, backup.Version);
        Assert.Equal(new DateTimeOffset(2001, 1, 1, 0, 0, 0, TimeSpan.Zero).AddSeconds(812345678.125), backup.Titles[0].DateAdded);
        Assert.Equal(new[] { "movies/12345", "series/23456", "tv-shows/34567" }, backup.Titles.Select(t => t.Id));
        Assert.Equal("tt0123456", backup.Titles[0].ImdbId);
        Assert.True(backup.SavedViews[0].IsPinned);
        Assert.Equal(7, backup.SavedViews[0].Options.MinimumImdbScore);
        Assert.Equal(WatchlistSort.TmdbScore, backup.SavedViews[0].Options.Sort);
        if (version == 1) Assert.Null(backup.Queue);
        else Assert.Equal(new[] { "tv-shows/34567", "movies/12345" }, backup.Queue!.Value);
        if (version < 3) Assert.Null(backup.Diary);
        else Assert.Equal("movies/99999", backup.Diary!.Value.Single().TitleId);
    }

    [Fact]
    public void RetainsUnicodeTitleRoutesWhenImportingAndReExporting()
    {
        var backup = Fixture("macos-unicode-v3");
        Assert.Equal("https://tubitv.com/en-gb/movies/12345/cafe%CC%81", backup.Titles[0].Url);
        Assert.Equal("https://tubitv.com/series/23456/%F0%90%90%80", backup.Titles[1].Url);
        Assert.Equal("फिल्म", Assert.Single(backup.Snapshot.Diary).Name);

        var imported = LibraryBackup.Preview(LibrarySnapshot.Empty, backup).Result;
        var roundTrip = LibraryBackup.Decode(LibraryBackup.Encode(imported)).Snapshot;
        Assert.Equal(backup.Titles.ToArray(), roundTrip.Titles.ToArray());
        Assert.Equal(backup.Snapshot.Diary.ToArray(), roundTrip.Diary.ToArray());
    }

    [Fact]
    public void ExportRoundTripAndSwiftImportFixture()
    {
        var original = Fixture("macos-v3").Snapshot;
        byte[] exported = LibraryBackup.Encode(original);
        using var json = JsonDocument.Parse(exported);
        Assert.False(json.RootElement.TryGetProperty("snapshot", out _));
        Assert.False(json.RootElement.TryGetProperty("settings", out _));
        Assert.Equal(3, json.RootElement.GetProperty("version").GetInt32());
        Assert.False(LibraryBackup.Preview(original, LibraryBackup.Decode(exported)).HasChanges);
        if (Environment.GetEnvironmentVariable("TUBI_DESK_WINDOWS_BACKUP_OUTPUT") is { } path)
            File.WriteAllBytes(path, exported);
    }

    [Fact]
    public void MergeRetainsLocalQueueDiaryAndViewContent()
    {
        var incoming = Fixture("macos-v3");
        var original = incoming.Snapshot;
        var film = original.Titles[0] with { IsFavourite = false, RuntimeSeconds = null };
        var view = original.SavedViews[0] with { IsPinned = false, Name = "Local view" };
        var local = original with { Titles = [film], Queue = [film.Id], SavedViews = [view], Diary = [],
            Collections = [original.Collections[0] with { TitleIds = [film.Id] }] };
        var preview = LibraryBackup.Preview(local, incoming);
        Assert.Equal(2, preview.NewTitles);
        Assert.Equal(1, preview.UpdatedTitles);
        Assert.Equal(1, preview.UpdatedViews);
        Assert.Equal(1, preview.UpdatedCollections);
        Assert.Equal(1, preview.NewViewings);
        Assert.Equal(new[] { "movies/12345", "tv-shows/34567" }, preview.Result.Queue);
        Assert.Equal("Local view", preview.Result.SavedViews[0].Name);
        Assert.True(preview.Result.SavedViews[0].IsPinned);
        Assert.False(LibraryBackup.Preview(preview.Result, incoming).HasChanges);
        Assert.False(LibraryBackup.Preview(preview.Result, Fixture("macos-v1")).HasChanges);
    }

    [Theory]
    [InlineData("https://tubitv.com.evil.example/movies/1234")]
    [InlineData("https://@tubitv.com/movies/1234")]
    [InlineData("https://tubitv.com:444/movies/1234")]
    [InlineData("https://tubitv.com/movies/1234/a%2Fb")]
    [InlineData("https://tubitv.com/movies/1234/../other")]
    [InlineData("https://tubitv.com/movies/1234/")]
    public void RejectsUnsafeTitleUrlsExceptOptionalTrailingSlash(string input)
    {
        if (input == "https://tubitv.com/movies/1234/")
            Assert.Equal("https://tubitv.com/movies/1234", Catalogue.ParseTitle(input)?.Url);
        else
            Assert.Null(Catalogue.ParseTitle(input));
    }

    [Fact]
    public void PreservesRegionAndEncodesSearchAsOneComponent()
    {
        var page = Catalogue.ParseTitle("https://www.tubitv.com:443/en-gb/movies/01234/r%C3%A9sum%C3%A9?x=y#z");
        Assert.Equal("movies/01234", page?.Id);
        Assert.Equal("https://tubitv.com/en-gb/movies/01234/r%C3%A9sum%C3%A9", page?.Url);
        Assert.Equal("https://tubitv.com/en-gb/movies/2345", page?.Trailer("2345"));
        Assert.Null(page?.Trailer("02345"));
        Assert.Equal("https://tubitv.com/search/a%2Fb%3F", Catalogue.Search(" a/b? "));
    }

    [Fact]
    public void CombinesFiltersSortsUnknownLastAndFindsTitlesByYear()
    {
        var library = Fixture("macos-v3").Snapshot;
        var film = library.Titles[0];
        var extra = film with { Id = "movies/6789", Url = "https://tubitv.com/movies/6789", ReleaseYear = 1997, RuntimeSeconds = null };
        var all = library with { Titles = library.Titles.Add(extra) };
        var scores = new Dictionary<string, Scores> { [film.Id] = new(7.2, 6.9) };
        var filtered = LibraryQueries.Watchlist(all, new()
        {
            UnwatchedOnly = true, Sort = WatchlistSort.ImdbScore, Kind = TitleKind.Film,
            ReleaseDecade = 1990, MaximumRuntimeMinutes = 91, MinimumImdbScore = 7
        }, "fixture film", scores);
        Assert.Equal(film, Assert.Single(filtered.Titles));
        Assert.True(filtered.HasUnknownRuntime);
        Assert.Equal(extra.Id, Assert.Single(LibraryQueries.QuickOpen(all, "fixture 1997")).Id);
        var sorted = LibraryQueries.Watchlist(all, WatchlistOptions.Default with { Sort = WatchlistSort.ShortestFirst }, "", scores);
        Assert.Equal(film, sorted.Titles[0]);
    }

    [Fact]
    public void DoubleFeatureHonoursExactBudgetAndDoesNotRepeatATitle()
    {
        var library = Fixture("macos-v3").Snapshot;
        var first = library.Titles[0] with { RuntimeSeconds = 3600 };
        var second = first with { Id = "movies/56789", Url = "https://tubitv.com/movies/56789", RuntimeSeconds = 5400 };
        var watched = first with { Id = "movies/87543", IsWatched = true, RuntimeSeconds = 100 };
        Assert.Null(LibraryQueries.PickPair([first, second, watched], 149));
        var pair = Assert.IsType<DoubleFeature>(LibraryQueries.PickPair([first, second, watched], 150));
        Assert.Equal(9000, pair.TotalSeconds);
        Assert.NotEqual(pair.First.Id, pair.Second.Id);
    }

    [Theory]
    [InlineData("{\"format\":\"tubi-desk-library\",\"version\":99}", BackupFailure.Unsupported)]
    [InlineData("{\"format\":\"other\",\"version\":1}", BackupFailure.Invalid)]
    [InlineData("{\"format\":\"tubi-desk-library\",\"version\":2,\"titles\":[],\"collections\":[],\"savedViews\":[],\"watchNextTitleIDs\":[\"movies/123\"]}", BackupFailure.Invalid)]
    [InlineData("{\"format\":\"tubi-desk-library\",\"version\":2,\"titles\":[null],\"collections\":[],\"savedViews\":[],\"watchNextTitleIDs\":[]}", BackupFailure.Invalid)]
    public void RejectsMalformedBackups(string text, BackupFailure reason)
    {
        Assert.Equal(reason, Assert.Throws<BackupException>(() => LibraryBackup.Decode(Encoding.UTF8.GetBytes(text))).Reason);
    }

    [Fact]
    public void RequiresTitleIdentityAndRejectsConflictingRuntimes()
    {
        var page = Catalogue.ParseTitle("https://tubitv.com/movies/12345")!;
        using var doc = JsonDocument.Parse("""
            {
              "url":"https://tubitv.com/movies/12345",
              "canonical":"https://tubitv.com/movies/12345",
              "videoDuration":"120",
              "catalogue":{"trailerIDs":["12345","9876"],"isFeatureFilm":true},
              "structuredData":["{\"@type\":\"Movie\",\"url\":\"https://tubitv.com/movies/12345\",\"name\":\"Fixture\",\"dateCreated\":\"1998\",\"duration\":\"PT90M\"}"]
            }
            """);
        var result = Assert.IsType<TitleDetails>(TitleDetails.Read(doc.RootElement, page));
        Assert.Null(result.Runtime);
        Assert.Equal(1998, result.Year);
        Assert.Equal("https://tubitv.com/movies/9876", result.Trailer);
        Assert.True(result.IsFeature);
        Assert.Null(TitleDetails.Read(doc.RootElement, Catalogue.ParseTitle("https://tubitv.com/movies/9876")!));
    }

    [Theory]
    [InlineData(7, 7, 1200)]
    [InlineData(8, 7, null)]
    [InlineData(7, 8, null)]
    public void OnlyTheMatchingCanonicalTvEpisodeCanProvidePlaybackDuration(int canonicalId, int entryId, int? duration)
    {
        var page = Catalogue.ParseTitle("https://tubitv.com/en-gb/tv-shows/7/s03-e05-second")!;
        var metadata = JsonSerializer.SerializeToElement(new
        {
            url = page.Url, canonical = $"https://tubitv.com/tv-shows/{canonicalId}/s03-e05-second",
            videoDuration = "1200",
            structuredData = new[] { $$"""
                {"@type":"TVEpisode","url":"https://tubitv.com/tv-shows/{{entryId}}/s03-e05-second",
                 "name":"S03:E05 - Second","duration":"PT20M"}
                """ },
            catalogue = new { seriesName = "A Series" }
        });
        var details = Assert.IsType<TitleDetails>(TitleDetails.Read(metadata, page));
        Assert.Equal(duration, details.PlaybackDuration(TitleKind.Episode));
        if (duration is not null)
            Assert.Equal("A Series · S03:E05 · Second", details.Episode!.DisplayName(details.Name!));
    }

}
