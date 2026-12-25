using System.Runtime.CompilerServices;
using TubiDesk.Infrastructure;

namespace TubiDesk.Integration.Tests;

[AttributeUsage(AttributeTargets.Method)]
public sealed class PublicServiceFactAttribute : FactAttribute
{
    public PublicServiceFactAttribute(
        [CallerFilePath] string? sourceFilePath = null,
        [CallerLineNumber] int sourceLineNumber = -1) : base(sourceFilePath, sourceLineNumber)
    {
        if (Environment.GetEnvironmentVariable("TUBI_DESK_LIVE_PUBLIC_SMOKE") != "1")
            Skip = "Explicit opt-in is required for requests to Tubi and IMDb.";
    }
}

public sealed class LivePublicServicesTests
{
    [PublicServiceFact]
    [Trait("Category", "Live")]
    public async Task TubiCategoriesExposeUsableRegionNeutralLinks()
    {
        using var client = Client();
        var categories = await new CategoryDirectory(client).LoadAsync("en-GB", CancellationToken.None);
        Assert.NotEmpty(categories);
    }

    [PublicServiceFact]
    [Trait("Category", "Live")]
    public async Task OfficialImdbDatasetPassesIntegrityChecksAndCanBeReopened()
    {
        var root = Directory.CreateTempSubdirectory("tubi-imdb-live-");
        try
        {
            using var client = Client();
            string path = Path.Combine(root.FullName, "imdb.gz");
            var source = new ImdbRatings(path, client);
            await source.RefreshAsync(force: true, CancellationToken.None);
            Assert.NotNull(source.Score("tt0111161"));
            var reopened = new ImdbRatings(path, client);
            await reopened.LoadAsync(CancellationToken.None);
            Assert.Equal(source.Score("tt0111161"), reopened.Score("tt0111161"));
        }
        finally { root.Delete(recursive: true); }
    }

    private static HttpClient Client() =>
        new(new SocketsHttpHandler { AllowAutoRedirect = false, UseCookies = false }) { Timeout = TimeSpan.FromSeconds(20) };
}
