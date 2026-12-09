using System.Net;
using System.Text.Json;

namespace TubiDesk.Infrastructure;

public sealed record WindowsRelease(Version Version, string Page, string Asset);
public sealed class UpdateRateLimitException : IOException;

public sealed class GitHubUpdates(HttpClient client)
{
    public const string Releases = "https://github.com/wwessex/Tubi-Desk/releases";

    public async Task<WindowsRelease?> CheckAsync(Version current, string architecture, CancellationToken cancellation)
    {
        const string api = "https://api.github.com/repos/wwessex/Tubi-Desk/releases?per_page=30";
        using var request = new HttpRequestMessage(HttpMethod.Get, api);
        request.Headers.Accept.ParseAdd("application/vnd.github+json");
        request.Headers.UserAgent.ParseAdd("TubiDesk");
        using var response = await client.SendAsync(request, HttpCompletionOption.ResponseHeadersRead, cancellation)
            .ConfigureAwait(false);
        if (response.StatusCode == HttpStatusCode.TooManyRequests || (response.StatusCode == HttpStatusCode.Forbidden
            && response.Headers.TryGetValues("X-RateLimit-Remaining", out var remaining) && remaining.Contains("0")))
            throw new UpdateRateLimitException();
        response.EnsureSuccessStatusCode();
        var body = await HttpBodies.ReadAsync(response.Content, 4 * 1024 * 1024, cancellation).ConfigureAwait(false);
        using var document = JsonDocument.Parse(body);
        return Select(document.RootElement, current, architecture);
    }

    public static WindowsRelease? Select(JsonElement releases, Version current, string architecture)
    {
        ArgumentOutOfRangeException.ThrowIfEqual(architecture is "x64" or "arm64", false);
        string[] extensions = [".msix", ".zip"];
        WindowsRelease? best = null;
        foreach (var release in releases.EnumerateArray())
        {
            if (release.GetProperty("draft").GetBoolean() || release.GetProperty("prerelease").GetBoolean())
                continue;
            string? tag = release.GetProperty("tag_name").GetString();
            if (tag is null || !tag.StartsWith('v') || !Version.TryParse(tag.AsSpan(1), out var version)
                || version.Build < 0 || version.Revision >= 0 || "v" + version != tag)
                continue;
            var baseline = new Version(current.Major, current.Minor, Math.Max(current.Build, 0));
            if (version <= baseline || (best is not null && version <= best.Version))
                continue;
            string stem = $"Tubi-Desk-{version}-windows-{architecture}";
            foreach (string extension in extensions)
            {
                string name = stem + extension;
                string assetUrl = $"{Releases}/download/{tag}/{name}";
                if (release.GetProperty("assets").EnumerateArray().Any(asset => asset.GetProperty("name").GetString() == name
                    && asset.GetProperty("browser_download_url").GetString() == assetUrl))
                {
                    best = new(version, $"{Releases}/tag/{tag}", assetUrl);
                    break;
                }
            }
        }
        return best;
    }
}
