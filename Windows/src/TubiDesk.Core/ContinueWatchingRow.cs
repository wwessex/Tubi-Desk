namespace TubiDesk.Core;

public abstract record ContinueWatchingAction
{
    public sealed record Resume(PlaybackPosition Position) : ContinueWatchingAction;
    public sealed record Next(TitlePage Episode) : ContinueWatchingAction;
    public sealed record ViewSeries(string Url) : ContinueWatchingAction;
}

public sealed record ContinueWatchingRow(string Id, IReadOnlyList<PlaybackPosition> Entries)
{
    public PlaybackPosition Latest => Entries[0];
    public string Label => Id.StartsWith("series/", StringComparison.Ordinal)
        ? Latest.Episode?.SeriesName ?? Latest.DisplayName : Latest.DisplayName;
    public IEnumerable<PlaybackPosition> Checkpoints => Entries.Where(position => position.Completion is null);
    public PlaybackPosition? Anchor => Latest.Completion == EpisodeCompletion.Finished ? Latest : null;
    public string? SeriesUrl => Latest.Page is { } page ? SeriesCatalogue.SeriesUrl(Latest.Episode?.SeriesId, page) : null;

    public ContinueWatchingAction? Action(TitlePage? successor, IReadOnlyList<PlaybackPosition> entries)
    {
        if (Anchor is not null && successor is not null)
        {
            var saved = entries.FirstOrDefault(position => position.Page?.Id == successor.Id);
            if (saved is null)
                return new ContinueWatchingAction.Next(successor);
            if (saved.Completion is null)
                return new ContinueWatchingAction.Resume(saved);
        }
        if (Checkpoints.FirstOrDefault() is { } checkpoint)
            return new ContinueWatchingAction.Resume(checkpoint);
        return Anchor is not null && SeriesUrl is { } url ? new ContinueWatchingAction.ViewSeries(url) : null;
    }

    public static ContinueWatchingRow[] Group(IReadOnlyList<PlaybackPosition> entries) => entries
        .GroupBy(position => SeriesCatalogue.NormaliseSeriesId(position.Episode?.SeriesId) is { } parent
            ? $"series/{parent}" : position.Page!.Id)
        .Select(group => new ContinueWatchingRow(group.Key, group.ToArray()))
        .Where(row => row.Action(null, entries) is not null).ToArray();
}
