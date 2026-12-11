using System.Collections.Concurrent;
using System.Globalization;
using System.Net;
using System.Net.Http.Headers;
using System.Text;
using System.Text.Json;
using TubiDesk.Core;

namespace TubiDesk.Infrastructure;

public sealed record TmdbScore(double Value, string Url);
public sealed record TmdbMatch(string? ImdbId, TmdbScore? Score);
public sealed record RatingTitle(TitleKind Kind, string? ImdbId, string? Name = null, int? Year = null);

public sealed class TmdbRatings(HttpClient client, string token)
{
    private readonly ConcurrentDictionary<RatingTitle, (TmdbMatch? Result, DateTimeOffset Until)> cache = new();
    private readonly SemaphoreSlim requests = new(1);
    private DateTimeOffset retryAfter;

    public static bool ValidToken(string value) => value.Length is > 0 and <= 4096 && value.All(c => c is >= '!' and <= '~');

    public async Task ValidateAsync(CancellationToken cancellation) =>
        _ = await GetAsync("authentication", cancellation).ConfigureAwait(false);

    public async Task<TmdbMatch?> MatchAsync(RatingTitle title, CancellationToken cancellation)
    {
        var key = LibraryBackup.IsImdbId(title.ImdbId) ? new(title.Kind, title.ImdbId) : title with { ImdbId = null };
        if (key.ImdbId is null && (key.Name is null || key.Year is null || key.Kind == TitleKind.Episode))
            return null;
        await requests.WaitAsync(cancellation).ConfigureAwait(false);
        try
        {
            var now = DateTimeOffset.UtcNow;
            if (cache.TryGetValue(key, out var value) && value.Until > now)
                return value.Result;
            if (retryAfter > now)
                return null;
            if (cache.Count >= 10_000)
                cache.Clear();
            try
            {
                var result = await ResolveAsync(key, cancellation).ConfigureAwait(false);
                cache[key] = (result, now.AddHours(1));
                return result;
            }
            catch (Exception ex) when ((ex is HttpRequestException or JsonException or IOException or OperationCanceledException)
                && !cancellation.IsCancellationRequested)
            {
                cache[key] = (null, now.AddMinutes(1));
                return null;
            }
        }
        finally { requests.Release(); }
    }

    private async Task<TmdbMatch?> ResolveAsync(RatingTitle title, CancellationToken cancellation)
    {
        if (title.ImdbId is { } imdbId)
        {
            var results = await GetAsync($"find/{imdbId}?external_source=imdb_id", cancellation).ConfigureAwait(false);
            return new(imdbId, ReadFindScore(results, title.Kind));
        }

        string type = title.Kind == TitleKind.Film ? "movie" : "tv";
        string yearKey = title.Kind == TitleKind.Film ? "year" : "first_air_date_year";
        var search = await GetAsync($"search/{type}?query={Uri.EscapeDataString(title.Name!)}&{yearKey}={title.Year}",
            cancellation).ConfigureAwait(false);
        var found = UniqueSearchMatch(search, title.Name!, title.Year!.Value);
        if (found is null)
            return null;

        string? externalId = null;
        try
        {
            var external = await GetAsync($"{type}/{Integer(found.Value, "id")}/external_ids", cancellation).ConfigureAwait(false);
            externalId = Text(external, "imdb_id");
        }
        catch (HttpRequestException) { }
        return new(LibraryBackup.IsImdbId(externalId) ? externalId : null, ReadScore(found.Value, title.Kind));
    }

    private async Task<JsonElement> GetAsync(string relative, CancellationToken cancellation)
    {
        var endpoint = new Uri("https://api.themoviedb.org/3/" + relative);
        using var request = new HttpRequestMessage(HttpMethod.Get, endpoint);
        request.Headers.Authorization = new AuthenticationHeaderValue("Bearer", token);
        using var response = await client.SendAsync(request, HttpCompletionOption.ResponseHeadersRead, cancellation)
            .ConfigureAwait(false);
        if (response.StatusCode == HttpStatusCode.TooManyRequests)
        {
            var now = DateTimeOffset.UtcNow;
            retryAfter = response.Headers.RetryAfter?.Date ?? now + (response.Headers.RetryAfter?.Delta ?? TimeSpan.FromMinutes(1));
            retryAfter = retryAfter > now.AddHours(1) ? now.AddHours(1) : retryAfter;
        }
        response.EnsureSuccessStatusCode();
        if (response.RequestMessage?.RequestUri != endpoint)
            throw new InvalidDataException("TMDB returned an unexpected service address.");
        var bytes = await HttpBodies.ReadAsync(response.Content, 2 * 1024 * 1024, cancellation).ConfigureAwait(false);
        using var document = JsonDocument.Parse(bytes);
        return document.RootElement.Clone();
    }

    public static TmdbScore? ReadFindScore(JsonElement payload, TitleKind kind)
    {
        string key = kind switch { TitleKind.Film => "movie_results", TitleKind.Series => "tv_results", _ => "tv_episode_results" };
        var matches = Array(payload, key);
        return matches.Length == 1 ? ReadScore(matches[0], kind) : null;
    }

    public static JsonElement? UniqueSearchMatch(JsonElement payload, string name, int year)
    {
        string expected = Normalise(name);
        if (expected.Length == 0 || Integer(payload, "total_pages") != 1)
            return null;

        var matches = Array(payload, "results").Where(result =>
        {
            string? date = Text(result, "release_date") ?? Text(result, "first_air_date");
            return Integer(result, "id") > 0 && date is { Length: >= 4 }
                && date[..4] == year.ToString(CultureInfo.InvariantCulture)
                && new[] { "title", "original_title", "name", "original_name" }.Any(key =>
                    Text(result, key) is { } text && Normalise(text) == expected);
        }).Take(2).ToArray();
        return matches.Length == 1 ? matches[0] : null;
    }

    private static TmdbScore? ReadScore(JsonElement result, TitleKind kind)
    {
        var id = Integer(result, "id");
        var average = Property(result, "vote_average");
        if (id is not > 0 || Integer(result, "vote_count") is not > 0 || average.ValueKind != JsonValueKind.Number
            || !average.TryGetDouble(out double score) || score is < 0 or > 10)
            return null;
        string? path = kind switch
        {
            TitleKind.Film => $"movie/{id}",
            TitleKind.Series => $"tv/{id}",
            _ when Integer(result, "show_id") is long show && show > 0
                && Integer(result, "season_number") is long season && season >= 0
                && Integer(result, "episode_number") is long episode && episode > 0 => $"tv/{show}/season/{season}/episode/{episode}",
            _ => null
        };
        return path is null ? null : new(score, "https://www.themoviedb.org/" + path);
    }

    private static string Normalise(string value) => string.Concat(value.Normalize(NormalizationForm.FormKD)
        .ToUpperInvariant().EnumerateRunes().Where(Rune.IsLetterOrDigit).Select(rune => rune.ToString()));

    private static JsonElement Property(JsonElement value, string key) =>
        value.ValueKind == JsonValueKind.Object && value.TryGetProperty(key, out var item) ? item : default;
    private static string? Text(JsonElement value, string key) =>
        Property(value, key) is { ValueKind: JsonValueKind.String } item ? item.GetString() : null;
    private static long? Integer(JsonElement value, string key) =>
        Property(value, key) is { ValueKind: JsonValueKind.Number } item && item.TryGetInt64(out long number) ? number : null;
    private static JsonElement[] Array(JsonElement value, string key) =>
        Property(value, key) is { ValueKind: JsonValueKind.Array } item ? item.EnumerateArray().ToArray() : [];
}
