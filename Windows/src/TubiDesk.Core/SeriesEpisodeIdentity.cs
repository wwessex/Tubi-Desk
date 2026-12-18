namespace TubiDesk.Core;

public sealed class SeriesEpisodeIdentity
{
    private SeriesEpisodeIdentity(string episodeId, string seriesId) => (EpisodeId, SeriesId) = (episodeId, seriesId);

    public string EpisodeId { get; }
    public string SeriesId { get; }

    public static SeriesEpisodeIdentity? From(SeriesCatalogue.EpisodeResult result) =>
        result is SeriesCatalogue.EpisodeResult.Verified(var page, var details) &&
        page.Kind == TitleKind.Episode && Catalogue.ParseTitle(page.Url) is { Kind: TitleKind.Episode } canonical &&
        canonical.Id == page.Id &&
        !details.IsUnavailable && SeriesCatalogue.NormaliseSeriesId(details.Episode?.SeriesId) is { } seriesId
            ? new SeriesEpisodeIdentity(page.Id, seriesId) : null;

    public static SeriesEpisodeIdentity? FromCheckpoint(PlaybackPosition checkpoint) =>
        checkpoint.IsValid && checkpoint.Page is { Kind: TitleKind.Episode } page &&
        SeriesCatalogue.NormaliseSeriesId(checkpoint.Episode?.SeriesId) is { } seriesId
            ? new SeriesEpisodeIdentity(page.Id, seriesId) : null;

    public bool MatchesCheckpoint(PlaybackPosition position) =>
        position.IsValid && position.Page?.Id == EpisodeId &&
        (position.Episode?.SeriesId is null || SeriesCatalogue.NormaliseSeriesId(position.Episode.SeriesId) == SeriesId);

    public bool MatchesCompletion(PlaybackPosition position) =>
        position.Completion is not null && MatchesCheckpoint(position);
}

public readonly record struct EpisodeWatchValue(bool? Watched, Guid? Revision);
