using System.IO.Compression;
using System.Text;
using System.Text.Json;
using TubiDesk.Core;
using TubiDesk.Infrastructure;

namespace TubiDesk.Integration.Tests;

public sealed class LocalServicesTests : IDisposable
{
    private readonly string temporary = Directory.CreateTempSubdirectory("tubi-desk-tests-").FullName;
    private static TitlePage Page(int number) => Catalogue.ParseTitle($"https://tubitv.com/movies/{number}")!;

    [Fact]
    public async Task WatchNextCompletionIsAtomicAndUndoKeepsRelationships()
    {
        string file = Path.Combine(temporary, "library.json");
        var store = new LibraryStore(file);
        await store.LoadAsync(TestContext());
        var first = Page(123);
        var second = Page(456);
        await Task.WhenAll(store.SaveAsync(first, "First", 1998, null, 4000, true),
            store.SaveAsync(second, "Second", 2001, null, 5000, true));
        await store.SaveAsync(first, "Duplicate", null, null, null, true);
        Assert.Equal(2, store.Snapshot.Titles.Length);
        Assert.Equal(2, store.Snapshot.Queue.Length);
        await store.SaveCollectionAsync(null, "Collection");
        var collection = Assert.Single(store.Snapshot.Collections);
        await store.SetMembershipAsync(collection.Id, first.Id, true);
        await store.SetFavouriteAsync(first.Id, true);
        await store.MarkWatchedAsync(first.Id, true, complete: true);
        Assert.Equal(second.Id, Assert.Single(store.Snapshot.Queue));
        Assert.Single(store.Snapshot.Diary);
        var reload = new LibraryStore(file);
        await reload.LoadAsync(TestContext());
        Assert.Equal(first.Id, Assert.Single(reload.Snapshot.Diary).TitleId);
        Assert.True(reload.Snapshot.Titles.Single(t => t.Id == first.Id).IsWatched);
        await store.UndoCompletionAsync();
        Assert.Contains(first.Id, store.Snapshot.Queue);
        Assert.Empty(store.Snapshot.Diary);
        Assert.True(store.Snapshot.Titles.Single(t => t.Id == first.Id).IsFavourite);
        Assert.False(store.Snapshot.Titles.Single(t => t.Id == first.Id).IsWatched);
        Assert.Contains(first.Id, Assert.Single(store.Snapshot.Collections).TitleIds);
        await store.MarkWatchedAsync(first.Id, true);
        await store.MarkWatchedAsync(first.Id, true, rewatch: true);
        Assert.Equal(2, store.Snapshot.Diary.Length);
        await store.RemoveAsync(first.Id);
        Assert.Equal(2, store.Snapshot.Diary.Length);
        Assert.Empty(Assert.Single(store.Snapshot.Collections).TitleIds);
    }

    [Fact]
    public async Task CancellingAndStalePreviewCannotChangeLibrary()
    {
        var store = new LibraryStore(Path.Combine(temporary, "library.json"));
        await store.LoadAsync(TestContext());
        var bytes = File.ReadAllBytes(Path.Combine(AppContext.BaseDirectory, "Fixtures", "macos-v3.json"));
        var incoming = LibraryBackup.Decode(bytes);
        var preview = LibraryBackup.Preview(store.Snapshot, incoming);
        using var cancelled = new CancellationTokenSource();
        cancelled.Cancel();
        await Assert.ThrowsAnyAsync<OperationCanceledException>(() => store.ApplyImportAsync(preview, cancelled.Token));
        Assert.Empty(store.Snapshot.Titles);
        await store.SaveAsync(Page(999), null, null, null, null);
        var error = await Assert.ThrowsAsync<BackupException>(() => store.ApplyImportAsync(preview, TestContext()));
        Assert.Equal(BackupFailure.PreviewChanged, error.Reason);
        Assert.Single(store.Snapshot.Titles);
    }

    [Fact]
    public async Task AFailedWriteLeavesThePublishedSnapshotUnchangedAndCanBeRetried()
    {
        string path = Path.Combine(temporary, "library.json");
        var store = new LibraryStore(path);
        await store.LoadAsync(TestContext());
        Directory.CreateDirectory(path);
        var failure = await Record.ExceptionAsync(() => store.SaveAsync(Page(123), null, null, null, null, true));
        Assert.True(failure is IOException or UnauthorizedAccessException);
        Assert.Empty(store.Snapshot.Titles);
        Assert.Empty(store.Snapshot.Queue);
        Directory.Delete(path);
        await store.SaveAsync(Page(123), null, null, null, null, true);
        Assert.Equal(Page(123).Id, Assert.Single(store.Snapshot.Queue));
    }

    [Fact]
    public async Task RemovingACollectionClearsTheSavedViewFilterAndKeepsItsPin()
    {
        var store = new LibraryStore(Path.Combine(temporary, "library.json"));
        await store.LoadAsync(TestContext());
        await store.SaveCollectionAsync(null, "Original");
        Guid id = Assert.Single(store.Snapshot.Collections).Id;
        await store.SaveViewAsync("Saved view", "test", WatchlistOptions.Default with { CollectionId = id });
        await store.EditViewAsync(Assert.Single(store.Snapshot.SavedViews).Id, view => view with { IsPinned = true });
        await store.SaveCollectionAsync(id, "Renamed");
        Assert.Equal(id, Assert.Single(store.Snapshot.SavedViews).Options.CollectionId);
        await store.DeleteCollectionAsync(id);
        var saved = Assert.Single(store.Snapshot.SavedViews);
        Assert.True(saved.IsPinned);
        Assert.Null(saved.Options.CollectionId);
        Assert.Equal("test", saved.Search);
    }

    [Fact]
    public async Task SeparateProgressAndSettingsSurviveReload()
    {
        var positions = new PlaybackStore(Path.Combine(temporary, "progress.json"));
        var film = new PlaybackPosition(Page(123).Url, "Fixture", 1998, 180, 5000);
        await positions.RecordAsync(film with { Seconds = 4 }, false, TestContext());
        Assert.Empty(positions.Films);
        await positions.RecordAsync(film, false, TestContext());
        await positions.RecordAsync(film with { Seconds = 181 }, false, TestContext());
        Assert.Equal(180, Assert.Single(positions.Films).Seconds);
        var restored = new PlaybackStore(Path.Combine(temporary, "progress.json"));
        await restored.LoadAsync(TestContext());
        Assert.Equal(film, Assert.Single(restored.Films));
        var settings = new SettingsStore(Path.Combine(temporary, "settings.json"));
        Assert.Equal(new Preferences(), await settings.ReadAsync(TestContext()));
        var updated = new Preferences(Autoplay: true, Appearance: Appearance.Light, Language: "fr");
        await settings.SaveAsync(updated, TestContext());
        Assert.Equal(updated, await settings.ReadAsync(TestContext()));
    }

    [Fact]
    public async Task ImdbRejectsCorruptDataAndParsesVerifiedRatings()
    {
        using var compressed = new MemoryStream();
        await using (var gzip = new GZipStream(compressed, CompressionMode.Compress, leaveOpen: true))
            await gzip.WriteAsync(Encoding.UTF8.GetBytes("tconst\taverageRating\tnumVotes\ntt0123456\t8.3\t900\ntt0123457\t6.2\t0\n"));
        compressed.Position = 0;
        var rating = Assert.Single(await ImdbRatings.ReadAsync(compressed, TestContext()));
        Assert.Equal(123456, rating.Key);
        Assert.Equal(83, rating.Value);
        using var truncated = new MemoryStream(compressed.ToArray()[..^4]);
        await Assert.ThrowsAsync<InvalidDataException>(() => ImdbRatings.ReadAsync(truncated, TestContext()));
        using var bad = new MemoryStream(Encoding.UTF8.GetBytes("corrupt"));
        await Assert.ThrowsAsync<InvalidDataException>(() => ImdbRatings.ReadAsync(bad, TestContext()));
    }

    [Fact]
    public void TmdbUsesUniqueNameYearMatchesAndKindSpecificResults()
    {
        using var results = JsonDocument.Parse("""
            {"total_pages":1,"results":[{"id":18,"title":"Les Fiancés","release_date":"1998-05-01"},
                {"id":28,"title":"Les Fiances","release_date":"2001-03-02"}]}
            """);
        Assert.Equal(18, TmdbRatings.UniqueSearchMatch(results.RootElement, "Les Fiances", 1998)?.GetProperty("id").GetInt32());
        Assert.Null(TmdbRatings.UniqueSearchMatch(results.RootElement, "Les Fiances", 1999));
        using var episode = JsonDocument.Parse("""
            {"tv_episode_results":[{"id":28,"show_id":50,"season_number":1,"episode_number":3,"vote_count":10,"vote_average":8.8}]}
            """);
        Assert.Equal("https://www.themoviedb.org/tv/50/season/1/episode/3", TmdbRatings.ReadFindScore(episode.RootElement, TitleKind.Episode)?.Url);
        Assert.Null(TmdbRatings.ReadFindScore(episode.RootElement, TitleKind.Film));
    }

    [Fact]
    public void UpdateSelectionRequiresAnExactWindowsArchitectureAsset()
    {
        using var releases = JsonDocument.Parse("""
            [
              {"draft":false,"prerelease":false,"tag_name":"v1.20.0","assets":[{"name":"Tubi-Desk-1.20.0-macOS-arm64.zip",
                "browser_download_url":"https://github.com/wwessex/Tubi-Desk/releases/download/v1.20.0/Tubi-Desk-1.20.0-macOS-arm64.zip"}]},
              {"draft":false,"prerelease":false,"tag_name":"v1.19.1","assets":[{"name":"Tubi-Desk-1.19.1-windows-arm64.msix",
                "browser_download_url":"https://github.com/wwessex/Tubi-Desk/releases/download/v1.19.1/Tubi-Desk-1.19.1-windows-arm64.msix"}]},
              {"draft":false,"prerelease":false,"tag_name":"v1.18.0","assets":[{"name":"Tubi-Desk-1.18.0-windows-x64.zip",
                "browser_download_url":"https://github.com/wwessex/Tubi-Desk/releases/download/v1.18.0/Tubi-Desk-1.18.0-windows-x64.zip"}]}
            ]
            """);
        Assert.Equal("https://github.com/wwessex/Tubi-Desk/releases/download/v1.18.0/Tubi-Desk-1.18.0-windows-x64.zip",
            GitHubUpdates.Select(releases.RootElement, new(1, 17, 1), "x64")?.Asset);
        Assert.Equal(new Version(1, 19, 1), GitHubUpdates.Select(releases.RootElement, new(1, 17, 1), "arm64")?.Version);
    }

    [Fact]
    public async Task CategoryParserAcceptsOnlySupportedTubiRoutes()
    {
        using var html = new MemoryStream(Encoding.UTF8.GetBytes("""
            <main><section><h2>Genres</h2>
            <a href="/en-gb/category/horror"> Horror </a>
            <a href="/en-gb/category/horror#again"> Duplicate </a>
            <a href="https://tubitv.com.example.org/category/foreign"> Foreign </a>
            <a href="/account/history"> History </a>
            </section></main>
            """));
        var link = Assert.Single(await CategoryDirectory.ParseAsync(html, new("https://tubitv.com/categories"), TestContext()));
        Assert.Equal(new CategoryLink("Genres", "Horror", "https://tubitv.com/en-gb/category/horror"), link);
    }

    [Fact]
    public async Task PublicTitleParserReadsInertCatalogueDataWithTitleIdentity()
    {
        using var html = new MemoryStream(Encoding.UTF8.GetBytes("""
            <head><link rel="canonical" href="/movies/123">
            <meta property="video:duration" content="5400">
            <script>window.__data = {"video":{"byId":{"123":{"id":123,"type":"v","imdb_id":"tt0123456",
                 "detailed_type":"movie","parent_id":undefined,"trailers":[{"id":42}],"name":"undefined is text"}}}};</script>
            <script type="application/ld+json">
              {"@type":"Movie","url":"https://tubitv.com/movies/123","name":"Fixture Film","dateCreated":"1998","duration":"PT90M"}
            </script></head>
            """));
        var page = Page(123);
        var details = Assert.IsType<TitleDetails>(await PublicTitleLookup.ParseAsync(html, page, new(page.Url), TestContext()));
        Assert.True(details.IsFeature);
        Assert.Equal(5400, details.Runtime);
        Assert.Equal("tt0123456", details.ImdbId);
        Assert.Equal("https://tubitv.com/movies/42", details.Trailer);
        html.Position = 0;
        Assert.Null(await PublicTitleLookup.ParseAsync(html, Page(456), new(page.Url), TestContext()));
    }

    private static CancellationToken TestContext() => CancellationToken.None;
    public void Dispose() => Directory.Delete(temporary, recursive: true);
}
