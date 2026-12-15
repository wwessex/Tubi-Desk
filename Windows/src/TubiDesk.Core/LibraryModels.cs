using System.Collections.Immutable;
using System.Text.Json.Serialization;

namespace TubiDesk.Core;

public enum WatchlistSort { DateAdded, ReleaseYear, ShortestFirst, ImdbScore, TmdbScore }

public sealed record WatchlistOptions
{
    public required bool UnwatchedOnly { get; init; }
    public TitleKind? Kind { get; init; }
    public required WatchlistSort Sort { get; init; }
    public int? ReleaseDecade { get; init; }
    [JsonPropertyName("minimumIMDbScore")]
    public int? MinimumImdbScore { get; init; }
    public int? MaximumRuntimeMinutes { get; init; }
    [JsonPropertyName("collectionID")]
    public Guid? CollectionId { get; init; }

    public static WatchlistOptions Default { get; } = new() { UnwatchedOnly = false, Sort = WatchlistSort.DateAdded };
}

public sealed record SavedTitle(
    string Id, string Url, string Name, DateTimeOffset DateAdded, bool IsFavourite, bool IsWatched,
    int? ReleaseYear = null, [property: JsonPropertyName("imdbID")] string? ImdbId = null, int? RuntimeSeconds = null)
{
    [JsonIgnore] public TitleKind Kind => Id.Split('/')[0] switch
    {
        "movies" => TitleKind.Film, "series" => TitleKind.Series, _ => TitleKind.Episode
    };
    [JsonIgnore] public string BaseName => TitleNames.BaseName(Name, ReleaseYear);
    [JsonIgnore] public string DisplayName => TitleNames.WithYear(Name, ReleaseYear);
    [JsonIgnore] public int? RuntimeMinutes => (RuntimeSeconds + 59) / 60;
}

public sealed record Collection(Guid Id, string Name,
    [property: JsonPropertyName("titleIDs")] ImmutableArray<string> TitleIds);

public sealed record SavedView(Guid Id, string Name, string Search, WatchlistOptions Options, bool IsPinned);

public sealed record Viewing(Guid Id, [property: JsonPropertyName("titleID")] string TitleId, string Name,
    string Url, DateTimeOffset WatchedOn, int? ReleaseYear = null)
{
    [JsonIgnore] public string DisplayName => TitleNames.WithYear(Name, ReleaseYear);
}

public sealed record LibrarySnapshot(
    ImmutableArray<SavedTitle> Titles,
    ImmutableArray<Collection> Collections,
    ImmutableArray<SavedView> SavedViews,
    ImmutableArray<string> Queue,
    ImmutableArray<Viewing> Diary)
{
    public static LibrarySnapshot Empty { get; } = new([], [], [], [], []);
}

public static class TitleNames
{
    public static string BaseName(string name, int? year)
    {
        string suffix = $" ({year})";
        return year is not null && name.Length > suffix.Length && name.EndsWith(suffix, StringComparison.Ordinal)
            ? name[..^suffix.Length]
            : name;
    }

    public static string WithYear(string name, int? year) =>
        year is null ? name : $"{BaseName(name, year)} ({year})";
}

public readonly record struct Scores(double? Imdb, double? Tmdb);

[JsonConverter(typeof(JsonStringEnumConverter<EpisodeCompletion>))]
public enum EpisodeCompletion { Finished, Dismissed }

public sealed record PlaybackPosition(string Url, string Name, int? ReleaseYear, int Seconds, int Duration,
    EpisodeDetails? Episode = null, EpisodeCompletion? Completion = null)
{
    [JsonIgnore] public TitlePage? Page => Catalogue.ParseTitle(Url);
    [JsonIgnore] public int Remaining => Duration - Seconds;
    [JsonIgnore] public string DisplayName => Episode?.DisplayName(Name) ?? TitleNames.WithYear(Name, ReleaseYear);
    [JsonIgnore] public bool IsValid => ((Page?.Kind == TitleKind.Film && Episode is null) ||
        (Page?.Kind == TitleKind.Episode && Episode is not null)) && !string.IsNullOrWhiteSpace(Name)
        && Duration is >= 1 and <= 86_400
        && (Completion is null ? Seconds >= 5 && Seconds < Duration - 2
            : Episode is not null && (Completion is EpisodeCompletion.Finished or EpisodeCompletion.Dismissed) && Seconds == Duration);
}
