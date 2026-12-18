using TubiDesk.Infrastructure;
using global::Windows.Security.Cryptography;
using global::Windows.Security.Cryptography.DataProtection;

namespace TubiDesk.Windows;

internal sealed class DeskServices(string root) : IDisposable
{
    private readonly Lazy<HttpClient> network = new(static () => new HttpClient(
        new SocketsHttpHandler { AllowAutoRedirect = false, UseCookies = false })
    {
        Timeout = TimeSpan.FromSeconds(20)
    });
    private bool disposed;
    private HttpClient Network
    {
        get
        {
            lock (network)
            {
                ObjectDisposedException.ThrowIf(disposed, this);
                return network.Value;
            }
        }
    }

    public string BrowserProfile { get; } = Path.Combine(root, "WebView2");
    public LibraryStore Library { get; } = new(Path.Combine(root, "Library.json"));
    private PlaybackStore? playback;
    public PlaybackStore Playback => playback ??= new(Path.Combine(root, "ContinueWatching.json"), Library);
    public SettingsStore Settings { get; } = new(Path.Combine(root, "Settings.json"));
    public string ArtworkPath { get; } = Path.Combine(root, "Artwork.json");
    public string CredentialPath { get; } = Path.Combine(root, "TMDB.credential");
    public GitHubUpdates Updates => new(Network);
    public CategoryDirectory Categories => new(Network);
    public PublicTitleLookup PublicTitles => new(Network);
    private ImdbRatings? imdb;
    public ImdbRatings Imdb => imdb ??= new(Path.Combine(root, "IMDb-title-ratings.dataset"), Network);
    public TmdbRatings? Tmdb { get; private set; }

    public async Task LoadCredentialAsync(CancellationToken cancellation)
    {
        if (!File.Exists(CredentialPath))
            return;
        var encrypted = await File.ReadAllBytesAsync(CredentialPath, cancellation);
        var clear = await new DataProtectionProvider().UnprotectAsync(CryptographicBuffer.CreateFromByteArray(encrypted));
        string token = CryptographicBuffer.ConvertBinaryToString(BinaryStringEncoding.Utf8, clear);
        if (!TmdbRatings.ValidToken(token))
            throw new InvalidDataException();
        Tmdb = new(Network, token);
    }

    public async Task ConnectAsync(string input, CancellationToken cancellation)
    {
        string token = input.Trim();
        if (!TmdbRatings.ValidToken(token))
            throw new ArgumentException("Enter a TMDB API read access token.");
        var service = new TmdbRatings(Network, token);
        await service.ValidateAsync(cancellation);
        var clear = CryptographicBuffer.ConvertStringToBinary(token, BinaryStringEncoding.Utf8);
        var encrypted = await new DataProtectionProvider("LOCAL=user").ProtectAsync(clear);
        CryptographicBuffer.CopyToByteArray(encrypted, out byte[] bytes);
        await AtomicFile.WriteAsync(CredentialPath, bytes, cancellation);
        Tmdb = service;
    }

    public void Disconnect()
    {
        File.Delete(CredentialPath);
        Tmdb = null;
    }

    public void Dispose()
    {
        lock (network)
        {
            disposed = true;
            if (network.IsValueCreated)
                network.Value.Dispose();
        }
    }
}
