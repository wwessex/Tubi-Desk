using System.Net.Http.Headers;
using System.Text.RegularExpressions;
using AngleSharp.Html.Parser;
using TubiDesk.Core;

namespace TubiDesk.Infrastructure;

public sealed record CategoryLink(string Section, string Name, string Address);

public sealed partial class CategoryDirectory(HttpClient client)
{
    public async Task<IReadOnlyList<CategoryLink>> LoadAsync(string language, CancellationToken cancellation)
    {
        var target = new Uri(Catalogue.Home + "categories");
        for (int attempt = 0; attempt < 4; attempt++)
        {
            using var request = new HttpRequestMessage(HttpMethod.Get, target);
            request.Headers.AcceptLanguage.Add(new StringWithQualityHeaderValue(language));
            using var response = await client.SendAsync(request, HttpCompletionOption.ResponseHeadersRead, cancellation)
                .ConfigureAwait(false);
            if ((int)response.StatusCode is >= 300 and < 400 && response.Headers.Location is { } location)
            {
                if (!Uri.TryCreate(target, location, out var next) || !Catalogue.IsTubi(next))
                    break;
                target = next;
                continue;
            }

            response.EnsureSuccessStatusCode();
            var html = await HttpBodies.ReadAsync(response.Content, 8 * 1024 * 1024, cancellation).ConfigureAwait(false);
            using var content = new MemoryStream(html, writable: false);
            var links = await ParseAsync(content, target, cancellation).ConfigureAwait(false);
            if (links.Count == 0)
                throw new InvalidDataException("Tubi’s category directory was empty.");
            return links;
        }
        throw new InvalidDataException("Tubi’s category directory redirected outside the catalogue.");
    }

    public static async Task<IReadOnlyList<CategoryLink>> ParseAsync(Stream html, Uri target, CancellationToken cancellation)
    {
        using var document = await new HtmlParser().ParseDocumentAsync(html, cancellation).ConfigureAwait(false);
        var categories = new List<CategoryLink>();
        var visited = new HashSet<(string Section, string Url)>();
        foreach (var section in document.QuerySelectorAll("main section"))
        {
            string heading = Clean(section.QuerySelector("h2")?.TextContent ?? "");
            if (heading.Length == 0)
                continue;
            foreach (var anchor in section.QuerySelectorAll("a[href]"))
            {
                if (!Uri.TryCreate(target, anchor.GetAttribute("href"), out var url) || !Catalogue.IsTubi(url)
                    || !CategoryPath().IsMatch(url.AbsolutePath))
                    continue;
                string label = Clean(anchor.TextContent);
                string canonical = new UriBuilder(url) { Fragment = "" }.Uri.AbsoluteUri;
                if (label.Length > 0 && visited.Add((heading, canonical)))
                    categories.Add(new(heading, label, canonical));
            }
        }
        return categories;
    }

    private static string Clean(string value) => string.Join(' ', value.Split((char[]?)null, StringSplitOptions.RemoveEmptyEntries));
    [GeneratedRegex(@"^/(?:[a-z]{2}-[a-z]{2}/)?(?:category|hubs|explore|live)/[^/]", RegexOptions.CultureInvariant)]
    private static partial Regex CategoryPath();
}
