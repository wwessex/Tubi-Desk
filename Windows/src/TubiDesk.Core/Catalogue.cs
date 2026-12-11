using System.Globalization;
using System.Text;
using System.Text.RegularExpressions;

namespace TubiDesk.Core;

public enum TitleKind { Film, Series, Episode }

public sealed record TitlePage(string Id, string Url, TitleKind Kind, string DefaultName)
{
    public string? Trailer(string id)
    {
        if (Kind == TitleKind.Episode || !ulong.TryParse(id, NumberStyles.None, CultureInfo.InvariantCulture, out var number)
            || number == 0 || number.ToString(CultureInfo.InvariantCulture) != id || Id.EndsWith("/" + id, StringComparison.Ordinal))
            return null;

        var first = new Uri(Url).Segments[1].TrimEnd('/');
        var prefix = Catalogue.IsLocale(first) ? first + "/" : "";
        return Catalogue.Home + prefix + "movies/" + id;
    }
}

public static partial class Catalogue
{
    public const string Home = "https://tubitv.com/";

    public static string Search(string query)
    {
        string term = query.Trim();
        string encoded = term is "." or ".." ? term.Replace(".", "%2E", StringComparison.Ordinal) : Uri.EscapeDataString(term);
        return Home + "search" + (term.Length == 0 ? "" : "/" + encoded);
    }

    public static bool IsHttps(Uri? uri) =>
        uri is { IsAbsoluteUri: true, Scheme: "https", Port: 443, UserInfo.Length: 0, Host.Length: > 0 }
        && uri.OriginalString.StartsWith("https://", StringComparison.OrdinalIgnoreCase)
        && !uri.OriginalString.Contains('\\') && !uri.Authority.Contains('@')
        && !uri.OriginalString.AsSpan(8).SplitBeforePath().Contains('@');

    private static ReadOnlySpan<char> SplitBeforePath(this ReadOnlySpan<char> value)
    {
        int separator = value.IndexOfAny('/', '?', '#');
        return separator < 0 ? value : value[..separator];
    }

    public static bool IsTubi(Uri? uri) => IsHttps(uri) && uri!.IdnHost is "tubitv.com" or "www.tubitv.com";
    public static bool CanEmbed(Uri? uri) => IsTubi(uri) || (IsHttps(uri) && uri!.IdnHost == "gdpr.tubi.tv");
    public static bool IsLocale(string value) => LocalePattern().IsMatch(value);

    public static TitlePage? ParseTitle(string? value)
    {
        if (!Uri.TryCreate(value, UriKind.Absolute, out var uri) || !IsTubi(uri))
            return null;

        var original = uri.OriginalString.AsSpan(8);
        int pathStart = original.IndexOfAny('/', '?', '#');
        if (pathStart < 0 || original[pathStart] != '/')
            return null;

        var path = original[(pathStart + 1)..];
        int suffix = path.IndexOfAny('?', '#');
        if (suffix >= 0)
            path = path[..suffix];
        if (path.EndsWith("/"))
            path = path[..^1];

        var segments = path.ToString().Split('/');
        int offset = IsLocale(segments[0]) ? 1 : 0;
        if (segments.Length - offset is < 2 or > 3)
            return null;
        TitleKind? kind = segments[offset] switch
        {
            "movies" => TitleKind.Film, "series" => TitleKind.Series, "tv-shows" => TitleKind.Episode, _ => null
        };
        string id = segments[offset + 1];
        if (kind is null || id.Length == 0 || !id.All(char.IsAsciiDigit))
            return null;

        string name = $"{kind} {id}";
        if (segments.Length - offset == 3)
        {
            string slug = Uri.UnescapeDataString(segments[^1]);
            if (slug.Length == 0 || !slug.EnumerateRunes().All(IsSlugCharacter))
                return null;
            var words = slug.Split(['-', '_'], StringSplitOptions.RemoveEmptyEntries);
            if (words.Length > 0)
                name = CultureInfo.InvariantCulture.TextInfo.ToTitleCase(string.Join(' ', words).ToLowerInvariant());
        }
        return new($"{segments[offset]}/{id}", Home + string.Join('/', segments), kind.Value, name);
    }

    // Match Foundation’s alphanumerics, including combining marks and supplementary letters.
    private static bool IsSlugCharacter(Rune value) =>
        value.Value is '-' or '_' || Rune.IsLetter(value) || Rune.IsNumber(value)
        || Rune.GetUnicodeCategory(value) is UnicodeCategory.NonSpacingMark
            or UnicodeCategory.SpacingCombiningMark or UnicodeCategory.EnclosingMark;

    public static bool IsErrorPage(string? value) =>
        Uri.TryCreate(value, UriKind.Absolute, out var uri) && IsTubi(uri) && ErrorPattern().IsMatch(uri.AbsolutePath);

    [GeneratedRegex(@"\A[a-z]{2}-[a-z]{2}\z", RegexOptions.CultureInvariant)]
    private static partial Regex LocalePattern();
    [GeneratedRegex(@"\A/static/web500(?:_[a-z]{2}-[A-Za-z]{2})?\.html\z", RegexOptions.CultureInvariant)]
    private static partial Regex ErrorPattern();
}
